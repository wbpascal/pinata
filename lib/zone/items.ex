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
          box: 8 | 9,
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
  equipment (box 8) and its cen. The connection reads them from the database at every map login (`load/3`,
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

  The stored end time (`expires_at`, UTC) is converted to the server-local wall-clock time of the wire
  (`Clock.local_time/1`) once, when the instance is loaded.

  The builders (`box_packets/1`, `cell_change/3`, `equip_change/3`) rely on every `Instance` encoding: `new/2`
  checked it. A flow that changes an attribute checks its range before it builds. The item flows of milestone 3 read
  this struct in `Zone.Handler.t().items` and replace it after a successful `Persistence` call
  (`docs/technical/flow-modules.md`, "Item flows"). `Zone.ItemMove` (item moves) is the first: it changes the item
  state with `put/2`, `delete/3` and `with_lot/2` and reads it with `fetch/3`, `first_empty/3` and `stackable?/1`.
  """

  import Bitwise

  alias Proto.Packets.CharClientItemCmd
  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemEquipchangeCmd
  alias Zone.Items.Instance

  @enforce_keys [:owner, :cen, :cells]
  defstruct @enforce_keys

  @type owner :: %{world_id: non_neg_integer(), account_id: pos_integer(), character_id: pos_integer()}
  @type cell :: {box :: 8 | 9, slot :: integer()}
  @type occupant :: Instance.t() | :unknown | :invalid
  @type t :: %__MODULE__{owner: owner(), cen: non_neg_integer(), cells: %{optional(cell()) => occupant()}}

  # 0x1047: a packet is closed once its records reach this many bytes (the record that crosses the mark is still in
  # it) or it holds 255 records (the count is one byte), as the original (Z12 §6.7).
  @chunk_bytes 8000
  @chunk_records 255

  @doc "Reads the item instances and the cen of a character (`Persistence.load_items/3`) into an item state."
  @spec load(non_neg_integer(), pos_integer(), pos_integer()) :: {:ok, t()} | {:error, :not_found | :database}
  def load(world_id, account_id, character_id) do
    with {:ok, loaded} <- Persistence.load_items(world_id, account_id, character_id) do
      {:ok, new(%{world_id: world_id, account_id: account_id, character_id: character_id}, loaded)}
    end
  end

  @doc "The item state of the loaded instances and cen: one cell per instance, its occupant checked against the game data."
  @spec new(owner(), Persistence.loaded_items()) :: t()
  def new(owner, %{cen: cen, instances: rows}) do
    %__MODULE__{owner: owner, cen: cen, cells: Map.new(rows, &{{&1.box, &1.slot}, occupant(&1)})}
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

  defp end_time(nil), do: nil

  defp end_time(%DateTime{} = expires_at),
    do: NaiveDateTime.from_erl!(Clock.local_time(DateTime.to_unix(expires_at)))

  @doc "The instance of a cell; `{:error, :empty}` for an empty cell, `:unknown` and `:invalid` for a skipped instance."
  @spec fetch(t(), 8 | 9, integer()) :: {:ok, Instance.t()} | {:error, :empty | :unknown | :invalid}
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
  @spec delete(t(), 8 | 9, integer()) :: t()
  def delete(%__MODULE__{cells: cells} = items, box, slot), do: %{items | cells: Map.delete(cells, {box, slot})}

  @doc """
  The lowest slot in `0..size - 1` of the box without an occupant; `:error` when every one is occupied. An unknown or
  unreadable instance occupies its cell.
  """
  @spec first_empty(t(), 8 | 9, pos_integer()) :: {:ok, non_neg_integer()} | :error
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

  @doc "The instances of a box, in slot order."
  @spec instances(t(), 8 | 9) :: [Instance.t()]
  def instances(%__MODULE__{cells: cells}, box) do
    for({{^box, _slot}, %Instance{} = instance} <- cells, do: instance) |> Enum.sort_by(& &1.slot)
  end

  @doc "The counts of the skipped instances over both boxes: unknown items and unreadable instances."
  @spec skipped(t()) :: %{unknown: non_neg_integer(), invalid: non_neg_integer()}
  def skipped(%__MODULE__{cells: cells}) do
    occupants = Map.values(cells)
    %{unknown: Enum.count(occupants, &(&1 == :unknown)), invalid: Enum.count(occupants, &(&1 == :invalid))}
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

  @doc "The location of a cell on the wire: `box <<< 10 ||| slot`."
  @spec location(8 | 9, 0..1023) :: 0..0xFFFF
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
