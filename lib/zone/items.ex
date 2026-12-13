defmodule Zone.Items.Instance do
  @moduledoc """
  One item instance of the item state (`Zone.Items`): its item key, cell, item ID, lot, upgrade, stored end time
  (`expires_at`, UTC) and its attribute (`Proto.Packets.ItemAttr`), whose end time is the server-local wall-clock
  time the wire shows. Every instance of a `Zone.Items` encodes.
  """

  @enforce_keys [:key, :box, :slot, :item_id, :lot, :upgrade, :expires_at, :attr]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          key: pos_integer(),
          box: 6 | 8 | 9,
          slot: 0..1023,
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          upgrade: 0..255,
          expires_at: DateTime.t() | nil,
          attr: Proto.Packets.ItemAttr.t()
        }
end

defmodule Zone.Items do
  @moduledoc """
  The item state of a Zone connection (ADR 0015): the item instances of the character's inventory (box 9) and
  equipment (box 8), its cen and its two soul stone counters (`hp_stones`, `sp_stones`). The counters are written
  only by `Persistence.buy_soul_stones/3` and `Persistence.use_soul_stone/3` (`Zone.SoulStone`). The connection reads them from the database at every map login (`load/3`,
  `Persistence.load_items/3`) and holds them in its handler state (`Zone.Handler.t().items`); neither the periodic
  save nor the hand-over of a map change carries them. The map instance holds only the equipment look
  (`equipment/1`, in `Zone.Player`).

  A cell holds one of three occupants:

  - a `Zone.Items.Instance`, sent and usable;
  - `:unknown`, an instance whose item has no game data row (`GameData.item/1` is `:error`);
  - `:invalid`, an instance whose stored attributes do not fit the item's class, whose attribute does not encode, or
    whose slot is outside 0..1023.

  The last two stay in the database, are not sent, are in no equipment look and keep their cell occupied; the
  connection writes one `warning` line per kind and login with the count (`skipped/1`).

  While the open NPC is a storage keeper the state also holds the account storage (`open_storage/2`): the instances of
  box 6 as cells of the same kinds, and its cen (`storage_cen`, `:closed` otherwise). `close_storage/1` drops both;
  `Zone.NpcMenu.closed/1` calls it wherever the open NPC is cleared. `storage_packets/1` builds the four `0x3C08`.

  The stored end time (`expires_at`, UTC) is converted to the server-local wall-clock time of the wire
  (`Clock.local_time/1`) once, when the instance is loaded.

  The builders (`box_packets/1`, `cell_change/3`, `equip_change/3`) rely on every `Instance` encoding: `new/2`
  checked it. A flow that changes an attribute checks its range before it builds.   (`docs/technical/flow-modules.md`, "Item flows") through `put/2`, `delete/3`, `put_cen/2` and `with_lot/2`.
  `belong/1` gives the rules of an instance (drop, delete), and `stored/1` its guarded stored form. `fresh_gm/2`
  builds a new instance for `&makeitem`; `free_slot/1` finds a cell among the 48 usable inventory cells.
  `Zone.Drop` uses `belong/1`, `stored/1` and `delete/3`; `Zone.ItemMove` uses `first_empty/3` and `stackable?/1`;
  `Zone.PickUp` uses `instances/2`, `first_empty/1`, `stackable?/1`, `with_lot/2`, `stored/1` and `put/2`;
  `Zone.ItemUse` uses `take_one/2` after a successful use; `Zone.Equip` uses `fetch/3`, `put/2`, `delete/3`,
  `stored/1`, `equipment/1`, `cell_change/3` and `equip_change/3`; `Zone.Removal` uses `instances/2`, `stored/1`,
  `delete/3`, `equipment/1`, `cell_change/3` and `equip_change/3`.
  """

  import Bitwise

  alias Proto.Packets.CharClientItemCmd
  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemEquipchangeCmd
  alias Proto.Packets.MenuOpenstorageCmd
  alias Zone.Items.Instance

  # the 48-cell inventory (capture-validation §19.7); extra inventory pages are not built
  @inventory_size 48

  # the classes whose fresh attribute needs tables or rules of a later milestone
  @not_created [:riding, :cosweapon, :cosshield, :furniture, :pup, :capsule, :closedcard, :opencard]
  # the classes that are created with their default attribute
  @plain [:skillscroll, :wtlicence, :gbcoin, :kq, :money, :decoration, :houseskin, :actionitem, :itemchest]
  # the classes with options: a fresh instance is identified, without options (option flag 1, as captured)
  @identified [:weapon, :armor, :shield, :boot, :amulet, :bracelet]

  # the account storage: 72 usable cells, four pages of 36 are sent (the premium sizes are not built)
  @storage_size 72
  @storage_pages 4
  @page_size 36

  @enforce_keys [:owner, :cen, :hp_stones, :sp_stones, :cells]
  defstruct @enforce_keys ++ [storage_cen: :closed]

  @type owner :: %{world_id: non_neg_integer(), account_id: pos_integer(), character_id: pos_integer()}
  @type cell :: {box :: 6 | 8 | 9, slot :: integer()}
  @type occupant :: Instance.t() | :unknown | :invalid
  @type t :: %__MODULE__{
          owner: owner(),
          cen: non_neg_integer(),
          hp_stones: non_neg_integer(),
          sp_stones: non_neg_integer(),
          cells: %{optional(cell()) => occupant()},
          storage_cen: :closed | non_neg_integer()
        }

  # 0x1047: a packet is closed once its records reach this many bytes (the record that crosses the mark is still in
  # it) or it holds 255 records (the count is one byte), as the original (Z12 §6.7).
  @chunk_bytes 8000
  @chunk_records 255

  @max_cen 9_223_372_036_854_775_807

  @lot_classes [:bytelot, :wordlot, :dwrdlot, :questitem, :recallscroll, :upsource, :upred, :upblue, :feed] ++
                 [:upgold, :noeffect, :enchant, :activeskill]
  # their fresh attribute needs tables or decisions of later milestones (riding table, card serials, furniture
  # position, end times); a wrong attribute would stay in the database
  @not_built_classes [:furniture, :decoration, :itemchest, :houseskin, :kqstep, :riding, :cosweapon, :cosshield] ++
                       [:actionitem, :capsule, :closedcard, :opencard, :money, :pup]

  @type fresh :: %{
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          upgrade: 0..255,
          expires_at: nil,
          attributes: %{optional(String.t()) => term()}
        }

  @doc "Reads the item instances, the cen and soul stone counters of a character (`Persistence.load_items/3`) into an item state."
  @spec load(non_neg_integer(), pos_integer(), pos_integer()) :: {:ok, t()} | {:error, :not_found | :database}
  def load(world_id, account_id, character_id) do
    with {:ok, loaded} <- Persistence.load_items(world_id, account_id, character_id) do
      {:ok, new(%{world_id: world_id, account_id: account_id, character_id: character_id}, loaded)}
    end
  end

  @doc """
  The item state of the loaded instances, cen and soul stone counters: one cell per instance, its occupant checked
  against the game data.
  """
  @spec new(owner(), Persistence.loaded_items()) :: t()
  def new(owner, %{cen: cen, hp_stones: hp_stones, sp_stones: sp_stones, instances: rows}) do
    %__MODULE__{
      owner: owner,
      cen: cen,
      hp_stones: hp_stones,
      sp_stones: sp_stones,
      cells: Map.new(rows, &{{&1.box, &1.slot}, occupant(&1)})
    }
  end

  defp occupant(row) do
    case GameData.item(row.item_id) do
      {:ok, {%{class: class}, _server}} -> instance(row, class)
      :error -> :unknown
    end
  end

  defp instance(%{slot: slot} = row, class) when slot in 0..1023 do
    stored = %{lot: row.lot, upgrade: row.upgrade, end_time: end_time(row.expires_at), attributes: row.attributes}

    with {:ok, attr} <- ItemAttr.from_stored(class, stored),
         {:ok, _bytes} <- ItemAttr.encode(attr) do
      %Instance{
        key: row.key,
        box: row.box,
        slot: slot,
        item_id: row.item_id,
        lot: row.lot,
        upgrade: row.upgrade,
        expires_at: row.expires_at,
        attr: attr
      }
    else
      :error -> :invalid
      {:error, :out_of_range} -> :invalid
    end
  end

  defp instance(_row, _class), do: :invalid

  @doc "The ID of the item with this `InxName` (byte-exact); of several rows with the name the last, as `Zone.Shop`."
  @spec id_of(binary()) :: {:ok, integer()} | :error
  def id_of(name) when is_binary(name) do
    case GameData.lookup(GameData.ItemInfo, :inx_name, name) do
      [] -> :error
      rows -> {:ok, List.last(rows).id}
    end
  end

  @doc """
  The stored form of a freshly created instance of an item for `&makeitem`. `lot` is `:full` (`MaxLot`) or a number;
  it counts only for a class with a lot and must lie in
  `1 .. min(max(MaxLot, 1), wire maximum)`, else `{:error, {:lot, max}}`. The attribute by class: the lot classes the
  default with the lot; weapons, armour, shields, boots and bracelets identified without options (`option_flag` 1);
  amulets the same with the first upgrade option byte 1; a bind item with one empty portal; an amount item with
  `MaxLot` as amount; skill scrolls, licences, coins and KQ items the default. The other classes need tables or
  decisions of later milestones: `{:error, {:class_not_built, class}}`. No random option roll, upgrade 0, no end time.
  """
  @spec fresh_gm(integer(), :full | integer()) ::
          {:ok, fresh()}
          | {:error, :unknown_item | {:lot, max :: pos_integer()} | {:class_not_built, GameData.ItemInfo.class()}}
  def fresh_gm(item_id, lot) do
    case GameData.item(item_id) do
      {:ok, {%{class: class, max_lot: max_lot}, _server}} ->
        with {:ok, lot} <- fresh_lot(class, max_lot, lot),
             {:ok, attr} <- fresh_attr(class, max_lot, lot) do
          {:ok, _bytes} = ItemAttr.encode(attr)
          stored = ItemAttr.to_stored(attr)

          {:ok,
           %{
             item_id: item_id,
             lot: stored.lot,
             upgrade: stored.upgrade,
             expires_at: nil,
             attributes: stored.attributes
           }}
        end

      :error ->
        {:error, :unknown_item}
    end
  end

  # -l counts only for a class with a lot; the lot of a class without one is ignored
  defp fresh_lot(class, max_lot, lot) do
    case ItemAttr.max_wire_lot(class) do
      {:ok, wire} ->
        max = min(max(max_lot, 1), wire)

        case lot do
          :full -> {:ok, max}
          n when is_integer(n) and n in 1..max//1 -> {:ok, n}
          n when is_integer(n) -> {:error, {:lot, max}}
        end

      :error ->
        {:ok, :none}
    end
  end

  defp fresh_attr(class, _max_lot, lot) when class in @lot_classes, do: {:ok, %{ItemAttr.default(class) | lot: lot}}

  defp fresh_attr(class, _max_lot, _lot) when class in [:weapon, :armor, :shield, :boot, :bracelet],
    do: {:ok, %{ItemAttr.default(class) | option_flag: 1}}

  # captured: NormalEar117 (first upgrade option byte 1)
  defp fresh_attr(:amulet, _max_lot, _lot),
    do: {:ok, %{ItemAttr.default(:amulet) | option_flag: 1, upgrade_option: <<1, 0::size(24 * 8)>>}}

  defp fresh_attr(:binditem, _max_lot, _lot),
    do: {:ok, %{ItemAttr.default(:binditem) | portals: [{0xFFFF, 10_000, 10_000}]}}

  defp fresh_attr(:amount, max_lot, _lot),
    do: {:ok, %{ItemAttr.default(:amount) | amount: max_lot |> max(0) |> min(0xFFFF_FFFF)}}

  defp fresh_attr(class, _max_lot, _lot) when class in [:skillscroll, :wtlicence, :gbcoin, :kq],
    do: {:ok, ItemAttr.default(class)}

  defp fresh_attr(class, _max_lot, _lot) when class in @not_built_classes, do: {:error, {:class_not_built, class}}

  @doc "The lowest free cell of the usable inventory (box 9, slots 0 to 47); a skipped occupant keeps its cell."
  @spec free_slot(t()) :: {:ok, 0..47} | :error
  def free_slot(%__MODULE__{} = items), do: first_empty(items)

  @doc """
  Puts a stored instance (the result of a `Persistence` operation) into its cell, checked as `new/2` checks a loaded
  one. Only a usable instance is stored; `:unknown` and `:invalid` leave the state unchanged.
  """
  @spec put_stored(t(), Persistence.item_instance()) :: {:ok, t(), Instance.t()} | {:error, :unknown | :invalid}
  def put_stored(%__MODULE__{} = items, row) do
    case occupant(row) do
      %Instance{} = instance -> {:ok, %{items | cells: Map.put(items.cells, {row.box, row.slot}, instance)}, instance}
      :unknown -> {:error, :unknown}
      :invalid -> {:error, :invalid}
    end
  end

  @doc "Sets the cen."
  @spec put_cen(t(), non_neg_integer()) :: t()
  def put_cen(%__MODULE__{} = items, cen) when is_integer(cen) and cen >= 0, do: %{items | cen: cen}

  @doc "The largest cen a character holds: the largest value of the `bigint` column `characters.money` (issue 166)."
  @spec max_cen() :: pos_integer()
  def max_cen, do: @max_cen

  defp end_time(nil), do: nil

  defp end_time(%DateTime{} = expires_at),
    do: NaiveDateTime.from_erl!(Clock.local_time(DateTime.to_unix(expires_at)))

  @doc "The instance of a cell; `{:error, :empty}` for an empty cell, `:unknown` and `:invalid` for a skipped instance."
  @spec fetch(t(), 6 | 8 | 9, integer()) :: {:ok, Instance.t()} | {:error, :empty | :unknown | :invalid}
  def fetch(%__MODULE__{cells: cells}, box, slot) do
    case cells do
      %{{^box, ^slot} => %Instance{} = instance} -> {:ok, instance}
      %{{^box, ^slot} => :unknown} -> {:error, :unknown}
      %{{^box, ^slot} => :invalid} -> {:error, :invalid}
      %{} -> {:error, :empty}
    end
  end

  @doc "The item state with the instance in its cell (`{instance.box, instance.slot}`), replacing any occupant."
  @spec put(t(), Instance.t()) :: t()
  def put(%__MODULE__{cells: cells} = items, %Instance{box: box, slot: slot} = instance),
    do: %{items | cells: Map.put(cells, {box, slot}, instance)}

  @doc "The item state without an occupant in the cell."
  @spec delete(t(), 6 | 8 | 9, integer()) :: t()
  def delete(%__MODULE__{cells: cells} = items, box, slot), do: %{items | cells: Map.delete(cells, {box, slot})}

  @doc """
  The lowest slot in `0..size - 1` of the box without an occupant; `:error` when every one is occupied. An unknown or
  unreadable instance occupies its cell.
  """
  @spec first_empty(t(), 6 | 8 | 9, pos_integer()) :: {:ok, non_neg_integer()} | :error
  def first_empty(%__MODULE__{cells: cells}, box, size) do
    case Enum.find(0..(size - 1)//1, &(not Map.has_key?(cells, {box, &1}))) do
      nil -> :error
      slot -> {:ok, slot}
    end
  end

  @doc "Whether the instance is a stack: its attribute is a lot (the original's `IsLot`)."
  @spec stackable?(Instance.t()) :: boolean()
  def stackable?(%Instance{attr: attr}), do: is_struct(attr, ItemAttr.Lot)

  @doc "The stackable instance with another lot (field and attribute)."
  @spec with_lot(Instance.t(), pos_integer()) :: Instance.t()
  def with_lot(%Instance{attr: %ItemAttr.Lot{} = attr} = instance, lot) when is_integer(lot) and lot > 0,
    do: %{instance | lot: lot, attr: %{attr | lot: lot}}

  @doc """
  One piece less of the instance in its cell: the new item state and the new content of the cell (`:empty` after the
  last piece). The lot of a `Proto.Packets.ItemAttr.Lot` attribute goes down with it. A flow calls it after its
  `Persistence` operation succeeded.
  """
  @spec take_one(t(), Instance.t()) :: {t(), :empty | Instance.t()}
  def take_one(%__MODULE__{cells: cells} = items, %Instance{box: box, slot: slot, lot: 1}),
    do: {%{items | cells: Map.delete(cells, {box, slot})}, :empty}

  def take_one(%__MODULE__{cells: cells} = items, %Instance{box: box, slot: slot, lot: lot, attr: attr} = instance)
      when lot > 1 do
    attr = if is_struct(attr, ItemAttr.Lot), do: %{attr | lot: lot - 1}, else: attr
    taken = %{instance | lot: lot - 1, attr: attr}
    {%{items | cells: Map.put(cells, {box, slot}, taken)}, taken}
  end

  @doc "The instances of a box, in slot order."
  @spec instances(t(), 6 | 8 | 9) :: [Instance.t()]
  def instances(%__MODULE__{cells: cells}, box) do
    for({{^box, _slot}, %Instance{} = instance} <- cells, do: instance) |> Enum.sort_by(& &1.slot)
  end

  @doc "The number of cells of the inventory (box 9): slots 0 to 47."
  @spec inventory_size() :: 48
  def inventory_size, do: @inventory_size

  @doc "The lowest inventory slot (box 9, 0 to 47) without an occupant; an unknown or unreadable instance keeps its cell."
  @spec first_empty(t()) :: {:ok, 0..47} | :error
  def first_empty(%__MODULE__{cells: cells}) do
    case Enum.find(0..(@inventory_size - 1), &(not Map.has_key?(cells, {9, &1}))) do
      nil -> :error
      slot -> {:ok, slot}
    end
  end

  @doc """
  The attribute of a freshly created instance of the item with the lot (Z11 §4.3, `iac_itemcreate` with `-o`): the
  one creation path (a shop purchase; `&makeitem` later). A stackable class gets the lot; a weapon, armor, shield,
  boots, amulet or bracelet is identified without options; a bind item gets one empty portal; an amount item its
  `MaxLot`. `:error` for the classes whose fresh values come from tables no milestone loads yet (mounts, costumes,
  furniture, pets, capsules, cards) and for an attribute that does not encode.
  """
  @spec fresh(GameData.ItemInfo.t(), pos_integer()) :: {:ok, ItemAttr.t()} | :error
  def fresh(%GameData.ItemInfo{class: class} = info, lot) do
    with {:ok, attr} <- fresh_shop_attr(class, info, lot),
         {:ok, _bytes} <- ItemAttr.encode(attr) do
      {:ok, attr}
    else
      :error -> :error
      {:error, :out_of_range} -> :error
    end
  end

  defp fresh_shop_attr(class, _info, _lot) when class in @not_created, do: :error

  defp fresh_shop_attr(class, _info, _lot) when class in @identified,
    do: {:ok, %{ItemAttr.default(class) | option_flag: 1}}

  defp fresh_shop_attr(:binditem, _info, _lot),
    do: {:ok, %{ItemAttr.default(:binditem) | portals: [{0xFFFF, 10_000, 10_000}]}}

  defp fresh_shop_attr(:amount, info, _lot), do: {:ok, %{ItemAttr.default(:amount) | amount: info.max_lot}}
  defp fresh_shop_attr(class, _info, _lot) when class in @plain, do: {:ok, ItemAttr.default(class)}

  defp fresh_shop_attr(class, _info, lot)
       when class in [
              :bytelot,
              :wordlot,
              :dwrdlot,
              :questitem,
              :recallscroll,
              :upsource,
              :upred,
              :upblue,
              :kqstep,
              :feed,
              :upgold,
              :noeffect,
              :enchant,
              :activeskill
            ],
       do: {:ok, %{ItemAttr.default(class) | lot: lot}}

  @doc """
  The belong row that rules an instance (Z04 §1.3): the row of the item's `BT_Inx`, or row 0 when that row binds on
  wearing (`PutOnBelonged` 1) and the instance is not bound. `:error` when the reference dangles or row 0 is missing.
  """
  @spec belong(Instance.t(), GameData.ItemInfo.t()) :: {:ok, GameData.BelongTypeInfo.t()} | :error
  def belong(%Instance{attr: attr}, %GameData.ItemInfo{} = info) do
    case GameData.follow(info, :bt_inx) do
      {:ok, %GameData.BelongTypeInfo{put_on_belonged: 1}} = row ->
        if Map.get(attr, :bound, false) == false, do: GameData.fetch(GameData.BelongTypeInfo, 0), else: row

      {:ok, %GameData.BelongTypeInfo{}} = row ->
        row

      :error ->
        :error
    end
  end

  @doc "The counts of the skipped instances over all boxes: unknown items and unreadable instances."
  @spec skipped(t()) :: %{unknown: non_neg_integer(), invalid: non_neg_integer()}
  def skipped(%__MODULE__{cells: cells}), do: count_skipped(Map.values(cells))

  @doc "The counts of the skipped instances of one box."
  @spec skipped(t(), 6 | 8 | 9) :: %{unknown: non_neg_integer(), invalid: non_neg_integer()}
  def skipped(%__MODULE__{cells: cells}, box), do: count_skipped(for({{^box, _slot}, o} <- cells, do: o))

  defp count_skipped(occupants),
    do: %{unknown: Enum.count(occupants, &(&1 == :unknown)), invalid: Enum.count(occupants, &(&1 == :invalid))}

  @doc """
  The item state with the account storage open: the cells of box 6 are replaced by the loaded instances (an
  occupant per row, checked as at login) and the storage cen is set.
  """
  @spec open_storage(t(), Persistence.account_storage()) :: t()
  def open_storage(%__MODULE__{} = items, %{cen: cen, instances: rows}) do
    items = close_storage(items)
    cells = Enum.reduce(rows, items.cells, &Map.put(&2, {&1.box, &1.slot}, occupant(&1)))
    %{items | cells: cells, storage_cen: cen}
  end

  @doc "The item state without the account storage: no cell of box 6, `storage_cen` `:closed`."
  @spec close_storage(t()) :: t()
  def close_storage(%__MODULE__{cells: cells} = items) do
    %{items | cells: Map.reject(cells, fn {{box, _slot}, _occupant} -> box == 6 end), storage_cen: :closed}
  end

  @doc "Sets the cen of the open account storage."
  @spec put_storage_cen(t(), non_neg_integer()) :: t()
  def put_storage_cen(%__MODULE__{} = items, cen) when is_integer(cen) and cen >= 0, do: %{items | storage_cen: cen}

  @doc "The usable cells of the account storage (box 6): slots 0 to 71."
  @spec storage_size() :: 72
  def storage_size, do: @storage_size

  @doc "The pages of the account storage that `storage_packets/1` sends."
  @spec storage_pages() :: 4
  def storage_pages, do: @storage_pages

  @doc """
  The four `0x3C08` of an opened account storage, in page order 0 to 3: page `p` holds the instances of box 6 in the
  slots `p * 36 .. p * 36 + 35`, in slot order. The records are those of `0x1047`; one byte 0 follows them (P02-B17).
  An unknown or unreadable instance is not sent.
  """
  @spec storage_packets(t()) :: [MenuOpenstorageCmd.t()]
  def storage_packets(%__MODULE__{storage_cen: cen} = items) when is_integer(cen) do
    instances = instances(items, 6)

    for page <- 0..(@storage_pages - 1) do
      records = Enum.filter(instances, &(div(&1.slot, @page_size) == page))

      %MenuOpenstorageCmd{
        cen: cen,
        pages: 0x10,
        page: page,
        open_type: 0,
        count: length(records),
        items: IO.iodata_to_binary(Enum.map(records, &record/1)) <> <<0>>
      }
    end
  end

  @doc "The equipment look: the worn instances (box 8) of known items."
  @spec equipment(t()) :: Persistence.Equipment.t()
  def equipment(%__MODULE__{} = items) do
    items
    |> instances(8)
    |> Enum.map(&%{slot: &1.slot, item_id: &1.item_id, upgrade: &1.upgrade})
    |> Persistence.Equipment.new()
  end

  @doc """
  The `0x1047` of the map login for box 9, then box 8: one record per instance in slot order, nothing for a box
  without an instance. A packet is closed once its records reach 8000 bytes or it holds 255 records; the first
  packet of a box has flag 1 (clear the box), later ones 0.
  """
  @spec box_packets(t()) :: [CharClientItemCmd.t()]
  def box_packets(%__MODULE__{} = items), do: Enum.flat_map([9, 8], &box(items, &1))

  defp box(items, box) do
    items
    |> instances(box)
    |> Enum.map(&record/1)
    |> chunks([], 0, [])
    |> Enum.with_index()
    |> Enum.map(fn {records, i} ->
      %CharClientItemCmd{
        count: length(records),
        box: box,
        flag: if(i == 0, do: 1, else: 0),
        items: IO.iodata_to_binary(records)
      }
    end)
  end

  defp record(%Instance{} = instance) do
    {:ok, bytes} = ItemAttr.encode(instance.attr)

    <<4 + byte_size(bytes), location(instance.box, instance.slot)::little-16, instance.item_id::little-16,
      bytes::binary>>
  end

  defp chunks([], [], _size, acc), do: Enum.reverse(acc)
  defp chunks([], current, _size, acc), do: Enum.reverse([Enum.reverse(current) | acc])

  defp chunks([record | rest], current, size, acc) do
    current = [record | current]
    size = size + byte_size(record)

    if size >= @chunk_bytes or length(current) >= @chunk_records,
      do: chunks(rest, [], 0, [Enum.reverse(current) | acc]),
      else: chunks(rest, current, size, acc)
  end

  @doc """
  The effective `BelongTypeInfo` row of an instance: the row of its item's `bt_inx`; a row with `put_on_belonged` 1
  restricts only a bound instance (attribute `bound`), an unbound one uses row 0 (Z04 §1.3). `:error` for an unknown
  item or a dangling `bt_inx`.
  """
  @spec belong(Instance.t()) :: {:ok, GameData.BelongTypeInfo.t()} | :error
  def belong(%Instance{} = instance) do
    with {:ok, {info, _server}} <- GameData.item(instance.item_id),
         {:ok, row} <- GameData.follow(info, :bt_inx) do
      if row.put_on_belonged == 1 and not Map.get(instance.attr, :bound, false),
        do: GameData.fetch(GameData.BelongTypeInfo, 0),
        else: {:ok, row}
    end
  end

  @doc "The stored form of an instance (`Persistence.item_instance()`): what an item operation of `Persistence` guards and writes."
  @spec stored(Instance.t()) :: Persistence.item_instance()
  def stored(%Instance{} = instance) do
    %{
      key: instance.key,
      box: instance.box,
      slot: instance.slot,
      item_id: instance.item_id,
      lot: instance.lot,
      upgrade: instance.upgrade,
      expires_at: instance.expires_at,
      attributes: ItemAttr.to_stored(instance.attr).attributes
    }
  end

  @doc "The location of a cell on the wire: `box <<< 10 ||| slot`."
  @spec location(6 | 8 | 9, 0..1023) :: 0..0xFFFF
  def location(box, slot), do: box <<< 10 ||| slot

  @doc "`0x3001`: the new content of `cell` (an instance or `:empty`); `other` is the other cell of the change."
  @spec cell_change(cell(), cell(), :empty | Instance.t()) :: ItemCellchangeCmd.t()
  def cell_change({box, slot}, {other_box, other_slot}, content) do
    %ItemCellchangeCmd{exchange: location(other_box, other_slot), location: location(box, slot), item: item(content)}
  end

  @doc "`0x3002`: the new content of the equipment slot (an instance or `:empty`); `other` is the other cell of the change."
  @spec equip_change(0..255, cell(), :empty | Instance.t()) :: ItemEquipchangeCmd.t()
  def equip_change(slot, {other_box, other_slot}, content) do
    %ItemEquipchangeCmd{exchange: location(other_box, other_slot), location: slot, item: item(content)}
  end

  defp item(:empty), do: <<0xFFFF::little-16>>

  defp item(%Instance{item_id: item_id, attr: attr}) do
    {:ok, bytes} = ItemAttr.item(item_id, attr)
    bytes
  end
end
