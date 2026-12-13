defmodule Persistence do
  @moduledoc "Database access: one function per business operation (ADR 0004)."

  use Boundary, deps: [Settings, Clock, Random], exports: [Supervisor, Release, Equipment]

  import Ecto.Query

  require Logger

  alias Persistence.Account
  alias Persistence.AccountStorage
  alias Persistence.Character
  alias Persistence.Equipment
  alias Persistence.GameLog
  alias Persistence.ItemInstance
  alias Persistence.ItemOperation
  alias Persistence.Password
  alias Persistence.Repo
  alias Persistence.Shortcut
  alias Persistence.Skill

  @storage 6
  @equipped 8
  @inventory 9

  @type character :: %{
          id: pos_integer(),
          slot: 0..5,
          name: binary(),
          level: pos_integer(),
          login_map: String.t(),
          race: non_neg_integer(),
          class: non_neg_integer(),
          gender: 0..1,
          hair: non_neg_integer(),
          hair_color: non_neg_integer(),
          face: non_neg_integer(),
          kq_map: String.t(),
          kq_x: non_neg_integer(),
          kq_y: non_neg_integer(),
          kq_date: DateTime.t(),
          tutorial_state: 0..3,
          tutorial_step: non_neg_integer(),
          rename_right: boolean(),
          rename_resets_relations: boolean(),
          equipment: Equipment.t()
        }

  @type new_character :: %{
          world_id: non_neg_integer(),
          account_id: pos_integer(),
          slot: 0..5,
          name: binary(),
          level: pos_integer(),
          exp: non_neg_integer(),
          login_map: String.t(),
          login_x: non_neg_integer(),
          login_y: non_neg_integer(),
          hp: non_neg_integer(),
          sp: non_neg_integer(),
          hp_stones: non_neg_integer(),
          sp_stones: non_neg_integer(),
          money: non_neg_integer(),
          race: non_neg_integer(),
          class: non_neg_integer(),
          gender: 0..1,
          hair: non_neg_integer(),
          hair_color: non_neg_integer(),
          face: non_neg_integer(),
          tutorial_state: 0..3,
          items: [
            %{box: non_neg_integer(), slot: non_neg_integer(), item_id: non_neg_integer(), lot: pos_integer()}
          ],
          skills: [non_neg_integer()],
          shortcuts: [%{slot: non_neg_integer(), code: non_neg_integer(), value: non_neg_integer()}]
        }

  @character_keys [
    :id,
    :slot,
    :name,
    :level,
    :login_map,
    :race,
    :class,
    :gender,
    :hair,
    :hair_color,
    :face,
    :kq_map,
    :kq_x,
    :kq_y,
    :kq_date,
    :tutorial_state,
    :tutorial_step,
    :rename_right,
    :rename_resets_relations
  ]

  @type loaded_character :: %{
          id: pos_integer(),
          slot: 0..5,
          name: binary(),
          level: pos_integer(),
          exp: non_neg_integer(),
          login_map: String.t(),
          login_x: non_neg_integer(),
          login_y: non_neg_integer(),
          hp: non_neg_integer(),
          sp: non_neg_integer(),
          race: non_neg_integer(),
          class: non_neg_integer(),
          gender: 0..1,
          hair: non_neg_integer(),
          hair_color: non_neg_integer(),
          face: non_neg_integer(),
          admin_level: 0..255
        }

  @type item_instance :: %{
          key: pos_integer(),
          box: 6 | 8 | 9,
          slot: integer(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          upgrade: 0..255,
          expires_at: DateTime.t() | nil,
          attributes: %{optional(String.t()) => term()}
        }
  @type loaded_items :: %{
          cen: non_neg_integer(),
          hp_stones: non_neg_integer(),
          sp_stones: non_neg_integer(),
          instances: [item_instance()]
        }

  @loaded_keys [:id, :slot, :name, :level, :exp, :login_map, :login_x, :login_y, :hp, :sp] ++
                 [:race, :class, :gender, :hair, :hair_color, :face, :admin_level]

  @doc "The characters of an account in a world, ordered by slot, each with its equipment (`Persistence.Equipment`)."
  @spec list_characters(non_neg_integer(), pos_integer()) :: {:ok, [character()]} | {:error, :database}
  def list_characters(world_id, user_no) do
    repo = Repo.active()

    transact(repo, "list_characters", fn ->
      characters =
        repo.all(
          from(c in Character.live(), where: c.world_id == ^world_id and c.account_id == ^user_no, order_by: c.slot)
        )

      items =
        from(i in ItemInstance,
          join: c in Character,
          on: i.character_id == c.id,
          where: c.world_id == ^world_id and c.account_id == ^user_no and i.box == @equipped and is_nil(c.deleted_at),
          order_by: [i.character_id, i.slot]
        )
        |> repo.all()
        |> Enum.group_by(& &1.character_id)

      {:ok,
       Enum.map(
         characters,
         &(&1 |> Map.take(@character_keys) |> Map.put(:equipment, Equipment.new(Map.get(items, &1.id, []))))
       )}
    end)
  end

  @doc """
  The character of the entry into the world (Zone): its stored state, without items and cen (`load_items/3`). The
  entry calls it once; a map change does not. It writes the game log row `world_entered` in its transaction.
  """
  @spec load_character(non_neg_integer(), pos_integer(), pos_integer()) ::
          {:ok, loaded_character()} | {:error, :not_found | :database}
  def load_character(world_id, account_id, id) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    transact(repo, "load_character", fn ->
      query =
        from(c in Character.live(), where: c.world_id == ^world_id and c.account_id == ^account_id and c.id == ^id)

      case repo.one(query) do
        nil -> {:error, :not_found}
        character -> loaded(repo, character, now)
      end
    end)
  end

  defp loaded(repo, character, now) do
    entered = %{account_id: character.account_id, character_id: character.id, map: character.login_map}

    with :ok <- GameLog.write(repo, :world_entered, now, entered), do: {:ok, Map.take(character, @loaded_keys)}
  end

  @doc """
  The item instances of inventory (box 9) and equipment (box 8) of a character, in box and slot order, its cen and
  its HP and SP soul stone counters, read by the Zone at every map login (ADR 0015). It writes nothing.
  """
  @spec load_items(non_neg_integer(), pos_integer(), pos_integer()) ::
          {:ok, loaded_items()} | {:error, :not_found | :database}
  def load_items(world_id, account_id, character_id) do
    repo = Repo.active()

    transact(repo, "load_items", fn ->
      row =
        repo.one(
          from(c in Character.live(),
            where: c.world_id == ^world_id and c.account_id == ^account_id and c.id == ^character_id,
            select: {c.money, c.hp_stones, c.sp_stones}
          )
        )

      case row do
        nil ->
          {:error, :not_found}

        {cen, hp_stones, sp_stones} ->
          {:ok, %{cen: cen, hp_stones: hp_stones, sp_stones: sp_stones, instances: instances(repo, character_id)}}
      end
    end)
  end

  defp instances(repo, character_id) do
    from(i in ItemInstance,
      where: i.character_id == ^character_id and (i.box == @inventory or i.box == @equipped),
      order_by: [i.box, i.slot]
    )
    |> repo.all()
    |> Enum.map(&instance/1)
  end

  defp instance(row) do
    %{
      key: row.id,
      box: row.box,
      slot: row.slot,
      item_id: row.item_id,
      lot: row.lot,
      upgrade: row.upgrade,
      expires_at: row.expires_at,
      attributes: row.attributes
    }
  end

  @type account_storage :: %{cen: non_neg_integer(), instances: [item_instance()]}

  @doc """
  The account storage of an account in a world, read when a player opens it: its cen (0 without a row of
  `account_storages`) and the item instances of box 6 in slot order, in one transaction. It writes nothing.
  """
  @spec load_account_storage(non_neg_integer(), pos_integer()) :: {:ok, account_storage()} | {:error, :database}
  def load_account_storage(world_id, account_id) do
    repo = Repo.active()

    transact(repo, "load_account_storage", fn ->
      cen =
        repo.one(
          from(s in AccountStorage, where: s.world_id == ^world_id and s.account_id == ^account_id, select: s.cen)
        ) || 0

      instances =
        from(i in ItemInstance,
          where:
            i.world_id == ^world_id and i.account_id == ^account_id and is_nil(i.character_id) and i.box == @storage,
          order_by: i.slot
        )
        |> repo.all()
        |> Enum.map(&instance/1)

      {:ok, %{cen: cen, instances: instances}}
    end)
  end

  @type storage_cen_move :: %{
          amount: pos_integer(),
          cen: non_neg_integer(),
          storage_cen: non_neg_integer()
        }

  @doc """
  Moves `amount` cen between the character and the account storage, in one transaction: the row of
  `account_storages` is created if it is missing, the character's cen and the storage cen are each updated under a
  guard on the expected balance (`cen`, `storage_cen`), and one game log row `storage_cen_deposited` or
  `storage_cen_withdrawn` is written (`cen_delta` is the character's change, `cen_after` its cen after,
  `details.storage_cen_after`). A guard that matches no row is `{:error, :mismatch}` and writes nothing.
  """
  @spec move_storage_cen(item_owner(), :deposit | :withdraw, storage_cen_move()) ::
          :ok | {:error, :mismatch | :database}
  def move_storage_cen(owner, direction, %{amount: amount, cen: cen, storage_cen: storage_cen})
      when direction in [:deposit, :withdraw] and amount > 0 and
             ((direction == :deposit and cen >= amount) or (direction == :withdraw and storage_cen >= amount)) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    {delta, type} = storage_cen_change(direction, amount)
    after_move = %{cen: cen + delta, storage_cen: storage_cen - delta}

    result =
      transact(repo, "move_storage_cen", fn ->
        write_storage_cen(repo, owner, %{cen: cen, storage_cen: storage_cen}, after_move, fn ->
          GameLog.write(repo, type, now, %{
            account_id: owner.account_id,
            character_id: owner.character_id,
            cen_delta: delta,
            cen_after: after_move.cen,
            details: %{"storage_cen_after" => after_move.storage_cen}
          })
        end)
      end)

    with {:ok, :done} <- result, do: :ok
  end

  defp storage_cen_change(:deposit, amount), do: {-amount, :storage_cen_deposited}
  defp storage_cen_change(:withdraw, amount), do: {amount, :storage_cen_withdrawn}

  # the row of the account storage if missing, then the character's cen and the storage cen, each guarded on the
  # expected balance, then the game log row
  defp write_storage_cen(repo, owner, expected, new, log) do
    repo.insert_all(
      AccountStorage,
      [%{world_id: owner.world_id, account_id: owner.account_id, cen: 0}],
      on_conflict: :nothing,
      conflict_target: [:world_id, :account_id]
    )

    character =
      from(c in Character.live(),
        where:
          c.id == ^owner.character_id and c.world_id == ^owner.world_id and c.account_id == ^owner.account_id and
            c.money == ^expected.cen
      )

    storage =
      from(s in AccountStorage,
        where: s.world_id == ^owner.world_id and s.account_id == ^owner.account_id and s.cen == ^expected.storage_cen
      )

    with {1, _} <- repo.update_all(character, set: [money: new.cen]),
         {1, _} <- repo.update_all(storage, set: [cen: new.storage_cen]),
         :ok <- log.() do
      {:ok, :done}
    else
      {0, _} -> {:error, :mismatch}
      {:error, :database} -> {:error, :database}
    end
  end

  @typedoc "The owner of the item instances of an item operation: the character, its account and world."
  @type item_owner :: %{world_id: non_neg_integer(), account_id: pos_integer(), character_id: pos_integer()}
  @typedoc "An item instance as the caller holds it: every write is guarded by these values."
  @type held_item :: %{
          required(:key) => pos_integer(),
          required(:box) => 6 | 8 | 9,
          required(:slot) => integer(),
          required(:lot) => pos_integer(),
          optional(:item_id) => 0..0xFFFF
        }
  @type item_cell :: {box :: 6 | 8 | 9, slot :: non_neg_integer()}

  # the box where `arrange_items/3` parks the rows that change their slot (a box that holds no item)
  @parking_box 63

  @doc """
  Moves a held item instance of the character to an empty cell (`Persistence.ItemOperation`, one `:change`), in one
  transaction. The cell may be in box 6 (the account storage, an instance without a character) or the character's
  boxes. A move inside one box writes no game log row; a move between boxes writes one `item_moved` row (the key, the
  item, its lot, `from_box`, `from_slot`, `box`, `slot`). `{:error, :mismatch}` when the stored instance is not the
  held one or the cell is taken; nothing is written then.
  """
  @spec move_item(item_owner(), held_item(), item_cell()) :: :ok | {:error, :mismatch | :database}
  def move_item(owner, item, {box, slot}) do
    change = %{character_id: stored_character(owner, box), box: box, slot: slot}

    log = fn _keys ->
      if item.box == box, do: [], else: [{:item_moved, moved_log(owner, item, {box, slot})}]
    end

    run_items("move_item", [{:change, expected(owner, item), change}], log)
  end

  @doc """
  Exchanges the cells of two held item instances of the character in one transaction, under the unique index of the
  cell: the instance with the lower key is parked at slot -1 of its own box, the other moves to its cell, then the
  first moves from slot -1 to the cell of the other. Inside one box it writes no game log row; between a box of the
  character and box 6 it writes two `item_moved` rows (in key order), each with its own from and to cell.
  """
  @spec exchange_items(item_owner(), held_item(), held_item()) :: :ok | {:error, :mismatch | :database}
  def exchange_items(owner, a, b) do
    [low, high] = Enum.sort_by([a, b], & &1.key)

    statements = [
      {:change, expected(owner, low), %{slot: -1}},
      {:change, expected(owner, high), %{character_id: stored_character(owner, low.box), box: low.box, slot: low.slot}},
      {:change, expected(owner, %{low | slot: -1}),
       %{character_id: stored_character(owner, high.box), box: high.box, slot: high.slot}}
    ]

    log = fn _keys ->
      if low.box == high.box do
        []
      else
        [
          {:item_moved, moved_log(owner, low, {high.box, high.slot})},
          {:item_moved, moved_log(owner, high, {low.box, low.slot})}
        ]
      end
    end

    run_items("exchange_items", statements, log)
  end

  @typedoc "One instance of an equipment change: the held instance, its item ID and the cell it goes to."
  @type equipment_move :: %{held: held_item(), item_id: 0..0xFFFF, to: item_cell()}
  @typedoc "The instance an equip binds: its key and its stored attributes with the bound flag."
  @type equipment_bind :: :none | {key :: pos_integer(), attributes :: %{optional(String.t()) => term()}}

  @doc """
  Changes the equipment of the character in one transaction (`Zone.Equip`): every move puts one held instance into
  the cell it goes to (an equip, the replaced piece, every conflicting piece, an unequip), and `bind` sets the
  attributes of the instance an equip binds in the last statement of that instance.

  Two moves form the exchange when each goes to the cell the other comes from; the caller passes at most one such
  pair. Every other move goes to a cell that is empty and that no other move names. The statements run in ascending
  key order of the moves (`Persistence.ItemOperation`); the exchange parks the pair's lower key at slot -1 of its
  box, moves the higher key, then moves the lower key from slot -1.

  Writes one game log row `item_moved` per move whose target box differs from its held box (the key, the item ID,
  the lot, `from_box`, `from_slot`, `to_box`, `to_slot`); becoming bound writes no row. `{:error, :mismatch}` when a
  stored instance is not the held one or a target cell is taken; nothing is written then.
  """
  @spec change_equipment(item_owner(), [equipment_move(), ...], equipment_bind()) ::
          :ok | {:error, :mismatch | :database}
  def change_equipment(owner, moves, bind) when moves != [] do
    moves = Enum.sort_by(moves, & &1.held.key)
    pair = equipment_pair(moves)
    statements = Enum.flat_map(moves, &equipment_statements(owner, &1, pair, bind))

    log = fn _keys ->
      for %{held: held} = move <- moves, elem(move.to, 0) != held.box do
        {to_box, to_slot} = move.to

        {:item_moved,
         item_log(owner, held.key, move.item_id, held.lot, %{
           "from_box" => held.box,
           "from_slot" => held.slot,
           "to_box" => to_box,
           "to_slot" => to_slot
         })}
      end
    end

    run_items("change_equipment", statements, log)
  end

  # the two moves that go to each other's cell: {lower key, higher key}, or :none
  defp equipment_pair(moves) do
    pairs =
      for a <- moves,
          b <- moves,
          a.held.key < b.held.key,
          a.to == {b.held.box, b.held.slot},
          b.to == {a.held.box, a.held.slot},
          do: {a, b}

    case pairs do
      [pair | _] -> pair
      [] -> :none
    end
  end

  defp equipment_statements(owner, move, {move, _high}, _bind),
    do: [{:change, expected(owner, move.held), %{slot: -1}}]

  defp equipment_statements(owner, move, {low, move}, bind) do
    [
      {:change, expected(owner, move.held), equipment_target(move, bind)},
      {:change, expected(owner, %{low.held | slot: -1}), equipment_target(low, bind)}
    ]
  end

  defp equipment_statements(owner, move, _pair, bind),
    do: [{:change, expected(owner, move.held), equipment_target(move, bind)}]

  defp equipment_target(%{held: held, to: {box, slot}}, {held_key, attributes}) when held_key == held.key,
    do: %{box: box, slot: slot, attributes: attributes}

  defp equipment_target(%{to: {box, slot}}, _bind), do: %{box: box, slot: slot}

  @doc """
  Merges the held source stack into the held target stack of the same item in one transaction: the source is
  deleted, the target gets the sum of the lots. Writes the game log row `item_merged` (the source key, its lot,
  `into_key`).
  """
  @spec merge_items(item_owner(), held_item(), held_item(), non_neg_integer()) :: :ok | {:error, :mismatch | :database}
  def merge_items(owner, source, target, item_id) do
    statements =
      by_key([
        {source.key, {:delete, expected(owner, source)}},
        {target.key, {:change, expected(owner, target), %{lot: source.lot + target.lot}}}
      ])

    log = fn _keys ->
      [{:item_merged, item_log(owner, source.key, item_id, source.lot, %{"into_key" => target.key})}]
    end

    run_items("merge_items", statements, log)
  end

  @doc """
  Moves `lot` of the held source stack onto the held target stack of the same item in one transaction (the
  split-and-merge); `lot` is below the source's lot. Writes the game log row `item_lot_moved` (the source key, the
  moved lot, `into_key`).
  """
  @spec move_item_lot(item_owner(), held_item(), held_item(), non_neg_integer(), pos_integer()) ::
          :ok | {:error, :mismatch | :database}
  def move_item_lot(owner, source, target, item_id, lot) when lot > 0 and lot < source.lot do
    statements =
      by_key([
        {source.key, {:change, expected(owner, source), %{lot: source.lot - lot}}},
        {target.key, {:change, expected(owner, target), %{lot: target.lot + lot}}}
      ])

    log = fn _keys -> [{:item_lot_moved, item_log(owner, source.key, item_id, lot, %{"into_key" => target.key})}] end
    run_items("move_item_lot", statements, log)
  end

  @typedoc """
  A held item instance that an auto-arrange changed, with its final state: deleted (merged into another), or its
  final slot and lot in the same box.
  """
  @type arranged_item :: %{
          key: pos_integer(),
          box: 8 | 9,
          slot: integer(),
          lot: pos_integer(),
          to: :deleted | {slot :: non_neg_integer(), lot :: pos_integer()}
        }
  @typedoc """
  A game log row of one step of an auto-arrange: a merge (`count` the source's lot) or a split-and-merge (`count` the
  moved lot).
  """
  @type arrange_log :: %{
          type: :item_merged | :item_lot_moved,
          key: pos_integer(),
          item_id: non_neg_integer(),
          count: pos_integer(),
          into_key: pos_integer()
        }

  @doc """
  Writes the final state of an auto-arrange (`Zone.Arrange`) in one transaction: every changed held item instance is
  deleted, gets its final lot, or gets its final slot (and lot). Rows that change their slot are parked first in the
  box 63 under their own slot (unique per row; the check of `slot` allows only -1 below zero), so that the unique
  index of the cell holds on PostgreSQL and SQLite at every statement; then each parked row moves to its final cell.
  The game log rows of the steps (`item_merged`, `item_lot_moved`, in the given order) are written in the same transaction; the arrange itself has no row.
  `{:error, :mismatch}` when a stored row differs from the held one; nothing is written then.
  """
  @spec arrange_items(item_owner(), [arranged_item(), ...], [arrange_log()]) :: :ok | {:error, :mismatch | :database}
  def arrange_items(owner, items, logs) do
    items = Enum.sort_by(items, & &1.key)

    phase1 =
      for item <- items do
        case item.to do
          :deleted -> {:delete, expected(owner, item)}
          {slot, lot} when slot == item.slot -> {:change, expected(owner, item), %{lot: lot}}
          {_slot, _lot} -> {:change, expected(owner, item), %{box: @parking_box}}
        end
      end

    phase2 =
      for %{to: {slot, lot}} = item <- items, slot != item.slot do
        changes = if lot == item.lot, do: %{box: item.box, slot: slot}, else: %{box: item.box, slot: slot, lot: lot}
        {:change, expected(owner, %{item | box: @parking_box}), changes}
      end

    log = fn _keys ->
      for l <- logs do
        {l.type, item_log(owner, l.key, l.item_id, l.count, %{"into_key" => l.into_key})}
      end
    end

    run_items("arrange_items", phase1 ++ phase2, log)
  end

  @doc """
  Splits `lot` off the held source stack into a new instance in an empty cell, in one transaction; `lot` is below the
  source's lot. The new instance has upgrade 0, no end time and no stored attributes. Writes the game log row
  `item_split` (the new key, the lot, `from_key`, `box`, `slot`) and returns the new key.
  """
  @spec split_item(item_owner(), held_item(), item_cell(), non_neg_integer(), pos_integer()) ::
          {:ok, pos_integer()} | {:error, :mismatch | :database}
  def split_item(owner, source, {box, slot}, item_id, lot) when lot > 0 and lot < source.lot do
    new = %{box: box, slot: slot, item_id: item_id, lot: lot, upgrade: 0, expires_at: nil, attributes: %{}}

    statements = [
      {:change, expected(owner, source), %{lot: source.lot - lot}},
      {:create, Map.merge(%{owner | character_id: stored_character(owner, box)}, new)}
    ]

    log = fn [key] ->
      [{:item_split, item_log(owner, key, item_id, lot, %{"from_key" => source.key, "box" => box, "slot" => slot})}]
    end

    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    transact(repo, "split_item", fn ->
      case ItemOperation.run(repo, now, statements, log) do
        {:ok, [key]} -> {:ok, key}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  defp run_items(operation, statements, log) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    result =
      transact(repo, operation, fn ->
        with {:ok, _keys} <- ItemOperation.run(repo, now, statements, log), do: {:ok, :done}
      end)

    case result do
      {:ok, :done} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp expected(owner, held),
    do: Map.merge(%{owner | character_id: stored_character(owner, held.box)}, Map.take(held, [:key, :box, :slot, :lot]))

  # An instance of the account storage (box 6) belongs to no character.
  defp stored_character(_owner, @storage), do: nil
  defp stored_character(owner, _box), do: owner.character_id

  defp moved_log(owner, item, {box, slot}) do
    item_log(owner, item.key, item.item_id, item.lot, %{
      "from_box" => item.box,
      "from_slot" => item.slot,
      "box" => box,
      "slot" => slot
    })
  end

  # The statements of two instances in ascending key order (Persistence.ItemOperation).
  defp by_key(keyed), do: keyed |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

  defp item_log(owner, key, item_id, count, details) do
    %{
      account_id: owner.account_id,
      character_id: owner.character_id,
      item_key: key,
      item_id: item_id,
      count: count,
      details: details
    }
  end

  @doc """
  Deletes a character's item instance when it is dropped on the ground, with one `item_dropped` game log row.
  The statement is guarded by key, owner, box, slot and lot; a stored row that differs returns `:mismatch`.
  """
  @spec drop_item(item_owner(), item_instance(), String.t()) :: :ok | {:error, :mismatch | :database}
  def drop_item(owner, instance, map), do: delete_item("drop_item", :item_dropped, owner, instance, map)

  @doc """
  Deletes a character's destroyed item instance, with one `item_destroyed` game log row, guarded as `drop_item/3`.
  """
  @spec destroy_item(item_owner(), item_instance(), String.t()) :: :ok | {:error, :mismatch | :database}
  def destroy_item(owner, instance, map), do: delete_item("destroy_item", :item_destroyed, owner, instance, map)

  @doc """
  Restores a dropped item under its original key after the map instance refuses it, with one `item_drop_returned`
  game log row. An occupied cell or taken key returns `:mismatch`.
  """
  @spec return_dropped_item(item_owner(), item_instance(), String.t()) :: :ok | {:error, :mismatch | :database}
  def return_dropped_item(owner, instance, map) do
    new =
      Map.merge(
        owner,
        Map.take(instance, [:key, :box, :slot, :item_id, :lot, :upgrade, :expires_at, :attributes])
      )

    log = fn _keys -> [ground_item_log(:item_drop_returned, owner, instance, map)] end
    run_items("return_dropped_item", [{:create, new}], log)
  end

  @typedoc "Where a picked-up item goes: its own row in the cell of the instance, or onto a held stack."
  @type pick_target :: :cell | {:stack, held_item()}

  @doc """
  Stores a picked-up ground item in one transaction, with one `item_picked_up` game log row. `:cell` creates the row
  under the instance's own key in its box and slot; `{:stack, held}` adds the instance's lot to the held stack and
  creates no row (the instance's key ends; the log row names both keys). `{:error, :mismatch}` when, for `:cell`, the
  cell or the key is taken, and for a stack, when the stored stack is not the held one; nothing is written then.
  """
  @spec pick_up_item(item_owner(), item_instance(), pick_target(), String.t()) ::
          :ok | {:error, :mismatch | :database}
  def pick_up_item(owner, instance, :cell, map) do
    new =
      Map.merge(
        owner,
        Map.take(instance, [:key, :box, :slot, :item_id, :lot, :upgrade, :expires_at, :attributes])
      )

    log = fn _keys -> [ground_item_log(:item_picked_up, owner, instance, map)] end
    run_items("pick_up_item", [{:create, new}], log)
  end

  def pick_up_item(owner, instance, {:stack, held}, map) do
    after_lot = held.lot + instance.lot
    {type, row} = ground_item_log(:item_picked_up, owner, instance, map)

    details = %{"into_key" => held.key, "box" => held.box, "slot" => held.slot, "lot_after" => after_lot}
    log = fn _keys -> [{type, %{row | details: details}}] end
    run_items("pick_up_item", [{:change, expected(owner, held), %{lot: after_lot}}], log)
  end

  defp delete_item(operation, type, owner, instance, map) do
    expected = Map.merge(owner, Map.take(instance, [:key, :box, :slot, :lot]))
    log = fn _keys -> [ground_item_log(type, owner, instance, map)] end
    run_items(operation, [{:delete, expected}], log)
  end

  defp ground_item_log(type, owner, instance, map) do
    {type,
     %{
       account_id: owner.account_id,
       character_id: owner.character_id,
       map: map,
       item_key: instance.key,
       item_id: instance.item_id,
       count: instance.lot,
       details: %{"box" => instance.box, "slot" => instance.slot}
     }}
  end

  @doc """
  Creates a character with its starting items, skills and shortcuts in one transaction, with the game log row
  `character_created` and one row `item_created` per starting item. The items are written as item instances
  (`Persistence.ItemOperation`, ADR 0015); two starting items in one cell (only possible with bad game data) are
  `{:error, :database}` with an `error` line.
  """
  @spec create_character(new_character()) :: {:ok, character()} | {:error, :slot_in_use | :name_taken | :database}
  def create_character(attrs) do
    repo = Repo.active()
    {related, fields} = Map.split(attrs, [:items, :skills, :shortcuts])

    fields =
      Map.merge(fields, %{
        name_key: Character.name_key(fields.name),
        kq_map: "",
        kq_x: 0,
        kq_y: 0,
        # kq_date is also the logged_at of the game log row.
        kq_date: DateTime.from_unix!(Clock.system_time(:second)),
        tutorial_step: 0
      })

    transact(repo, "create_character", fn ->
      slot_taken? =
        repo.exists?(
          from(c in Character.live(),
            where: c.world_id == ^fields.world_id and c.account_id == ^fields.account_id and c.slot == ^fields.slot
          )
        )

      if slot_taken?, do: {:error, :slot_in_use}, else: insert_character(repo, fields, related)
    end)
  end

  defp insert_character(repo, fields, related) do
    changeset =
      %Character{}
      |> Ecto.Changeset.change(fields)
      |> Ecto.Changeset.unique_constraint(:slot, name: :characters_world_id_account_id_slot_index)
      |> Ecto.Changeset.unique_constraint(:name_key, name: :characters_world_id_name_key_index)
      |> Ecto.Changeset.foreign_key_constraint(:account_id)

    case repo.insert(changeset) do
      {:ok, character} -> insert_related(repo, character, related)
      # Leaves the transaction: on PostgreSQL a failed statement aborts it (D02-B2 fixed).
      {:error, changeset} -> {:error, insert_error(changeset)}
    end
  end

  defp insert_error(%{errors: errors}) do
    cond do
      Keyword.has_key?(errors, :name_key) -> :name_taken
      Keyword.has_key?(errors, :slot) -> :slot_in_use
      true -> :database
    end
  end

  defp insert_related(repo, character, related) do
    id = character.id

    rows = [
      {Skill, Enum.map(related.skills, &%{character_id: id, skill_id: &1})},
      {Shortcut, Enum.map(related.shortcuts, &Map.put(&1, :character_id, id))}
    ]

    if Enum.all?(rows, fn {schema, list} -> inserted?(repo, schema, list) end) do
      insert_items(repo, character, related.items)
    else
      {:error, :database}
    end
  end

  # The starting items through the item helper, with character_created and one item_created row per item.
  defp insert_items(repo, character, items) do
    owner = %{world_id: character.world_id, account_id: character.account_id, character_id: character.id}

    creates =
      for i <- items do
        new = %{box: i.box, slot: i.slot, item_id: i.item_id, lot: i.lot, upgrade: 0, expires_at: nil, attributes: %{}}
        {:create, Map.merge(owner, new)}
      end

    log = fn keys ->
      created = %{account_id: character.account_id, character_id: character.id, details: %{"slot" => character.slot}}

      [
        {:character_created, created}
        | for {i, key} <- Enum.zip(items, keys) do
            {:item_created,
             %{
               account_id: character.account_id,
               character_id: character.id,
               item_key: key,
               item_id: i.item_id,
               count: i.lot,
               details: %{"box" => i.box, "slot" => i.slot}
             }}
          end
      ]
    end

    case ItemOperation.run(repo, character.kq_date, creates, log) do
      {:ok, _keys} ->
        equipment =
          Equipment.new(for %{box: @equipped} = i <- items, do: %{slot: i.slot, item_id: i.item_id, upgrade: 0})

        {:ok, character |> Map.take(@character_keys) |> Map.put(:equipment, equipment)}

      {:error, :mismatch} ->
        Logger.error("Persistence: the database failed in create_character: a starting item cell is occupied")
        {:error, :database}

      {:error, :database} ->
        {:error, :database}
    end
  end

  defp inserted?(_repo, _schema, []), do: true

  defp inserted?(repo, schema, list) do
    n = length(list)
    match?({^n, _}, repo.insert_all(schema, list))
  end

  @doc """
  Marks the character in a slot of an account and world as deleted (`deleted_at`), in one transaction (D02-B4
  fixed), with the game log row `character_deleted`. Its item instances, skills and shortcuts stay; its slot and its
  name are free at once. `restore_character/1` undoes it. `:guild_master` is for the guild milestone; nothing
  returns it yet.
  """
  @spec delete_character(non_neg_integer(), pos_integer(), non_neg_integer()) ::
          :ok | {:error, :not_found | :guild_master | :database}
  def delete_character(world_id, account_id, slot) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    result =
      transact(repo, "delete_character", fn ->
        query =
          from(c in Character.live(),
            where: c.world_id == ^world_id and c.account_id == ^account_id and c.slot == ^slot,
            select: c.id
          )

        case repo.one(query) do
          nil -> {:error, :not_found}
          id -> delete_by_id(repo, id, %{account_id: account_id, character_id: id, details: %{"slot" => slot}}, now)
        end
      end)

    with {:ok, :deleted} <- result, do: :ok
  end

  defp delete_by_id(repo, id, logged, now) do
    query = from(c in Character.live(), where: c.id == ^id)

    case repo.update_all(query, set: [deleted_at: now]) do
      {1, _} -> with :ok <- GameLog.write(repo, :character_deleted, now, logged), do: {:ok, :deleted}
      {0, _} -> {:error, :not_found}
    end
  end

  @type restored :: %{world_id: non_neg_integer(), account_id: pos_integer(), slot: 0..5}

  @doc """
  Restores a deleted character by its id (the operator command `Persistence.Release.restore_character/1`): clears
  `deleted_at`. Refused when the character does not exist, is not deleted, or when a live character has its slot
  (`:slot_in_use`, checked first) or its name (`:name_taken`). Writes no game log row.
  """
  @spec restore_character(pos_integer()) ::
          {:ok, restored()} | {:error, :not_found | :not_deleted | :slot_in_use | :name_taken | :database}
  # An id above the 64-bit range is not a character; the database would refuse it as a parameter.
  def restore_character(id) when is_integer(id) and id > 9_223_372_036_854_775_807, do: {:error, :not_found}

  def restore_character(id) when is_integer(id) and id > 0 do
    repo = Repo.active()

    transact(repo, "restore_character", fn ->
      # The only read of a deleted row.
      case repo.one(from(c in Character, where: c.id == ^id)) do
        nil -> {:error, :not_found}
        %Character{deleted_at: nil} -> {:error, :not_deleted}
        %Character{} = character -> restore_free(repo, character)
      end
    end)
  end

  defp restore_free(repo, character) do
    %Character{world_id: world_id, account_id: account_id, slot: slot, name_key: key} = character
    slot_query = from(c in Character.live(), where: c.world_id == ^world_id and c.account_id == ^account_id)
    slot_query = from(c in slot_query, where: c.slot == ^slot)
    name_query = from(c in Character.live(), where: c.world_id == ^world_id and c.name_key == ^key)

    cond do
      repo.exists?(slot_query) -> {:error, :slot_in_use}
      repo.exists?(name_query) -> {:error, :name_taken}
      true -> undelete(repo, character)
    end
  end

  defp undelete(repo, character) do
    query = from(c in Character, where: c.id == ^character.id and not is_nil(c.deleted_at))

    case repo.update_all(query, set: [deleted_at: nil]) do
      {1, _} -> {:ok, %{world_id: character.world_id, account_id: character.account_id, slot: character.slot}}
      {0, _} -> {:error, :not_deleted}
    end
  end

  @type tutorial_item :: %{box: 8 | 9, slot: non_neg_integer(), item_id: non_neg_integer(), lot: pos_integer()}

  @doc """
  Sets the tutorial state of the character in a slot from 0 to 2 (skipped) and stores the tutorial items as item
  instances (`Persistence.ItemOperation`), with one game log row `item_created` per stored item, in one transaction.
  An item whose cell is occupied is not stored (D02 §8, "Duplicate Inven Cell ... (Skipped)"); the result lists these.
  """
  @spec skip_tutorial(non_neg_integer(), pos_integer(), non_neg_integer(), [tutorial_item()]) ::
          {:ok, [tutorial_item()]} | {:error, :not_found | :database}
  def skip_tutorial(world_id, account_id, slot, items) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    transact(repo, "skip_tutorial", fn ->
      query =
        from(c in Character.live(),
          where: c.world_id == ^world_id and c.account_id == ^account_id and c.slot == ^slot and c.tutorial_state == 0
        )

      with id when is_integer(id) <- repo.one(select(query, [c], c.id)),
           {1, _} <- repo.update_all(query, set: [tutorial_state: 2]) do
        owner = %{world_id: world_id, account_id: account_id, character_id: id}
        {occupied, free} = Enum.split_with(items, &occupied?(repo, id, &1))
        give_tutorial_items(repo, now, owner, free, occupied)
      else
        _not_found -> {:error, :not_found}
      end
    end)
  end

  defp occupied?(repo, id, item) do
    repo.exists?(from(i in ItemInstance, where: i.character_id == ^id and i.box == ^item.box and i.slot == ^item.slot))
  end

  defp give_tutorial_items(repo, now, owner, free, occupied) do
    creates =
      for i <- free do
        new = %{box: i.box, slot: i.slot, item_id: i.item_id, lot: i.lot, upgrade: 0, expires_at: nil, attributes: %{}}
        {:create, Map.merge(owner, new)}
      end

    log = fn keys ->
      for {i, key} <- Enum.zip(free, keys) do
        {:item_created,
         %{
           account_id: owner.account_id,
           character_id: owner.character_id,
           item_key: key,
           item_id: i.item_id,
           count: i.lot,
           details: %{"box" => i.box, "slot" => i.slot}
         }}
      end
    end

    case ItemOperation.run(repo, now, creates, log) do
      {:ok, _keys} ->
        {:ok, occupied}

      {:error, :mismatch} ->
        Logger.error("Persistence: the database failed in skip_tutorial: a tutorial item cell is occupied")
        {:error, :database}

      {:error, :database} ->
        {:error, :database}
    end
  end

  @type stone_kind :: :hp | :sp

  @type stone_owner :: %{world_id: non_neg_integer(), account_id: pos_integer(), character_id: pos_integer()}

  @type stone_purchase :: %{
          number: pos_integer(),
          price: non_neg_integer(),
          cen: non_neg_integer(),
          stones: non_neg_integer()
        }

  @doc """
  Buys `number` HP or SP soul stones for the whole `price`, in one transaction: one update of the live character,
  guarded on the expected stored cen (`cen`) and soul stone count (`stones`), that takes the price and adds the
  stones, and the game log row `soul_stones_bought`. A guard that matches no row (the stored values differ, or the
  character is gone) is `{:error, :mismatch}` and writes nothing.
  """
  @spec buy_soul_stones(stone_owner(), stone_kind(), stone_purchase()) :: :ok | {:error, :mismatch | :database}
  def buy_soul_stones(owner, kind, %{number: number, price: price, cen: cen, stones: stones})
      when kind in [:hp, :sp] and number > 0 and price >= 0 and cen >= price do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    column = stone_column(kind)

    result =
      transact(repo, "buy_soul_stones", fn ->
        query =
          from(c in stone_query(owner, column, stones), where: c.money == ^cen)

        logged = %{
          account_id: owner.account_id,
          character_id: owner.character_id,
          count: number,
          cen_delta: -price,
          cen_after: cen - price,
          details: %{"kind" => Atom.to_string(kind), "stones_after" => stones + number}
        }

        query
        |> repo.update_all(set: [{:money, cen - price}, {column, stones + number}])
        |> stones_written(repo, :soul_stones_bought, now, logged)
      end)

    with {:ok, :done} <- result, do: :ok
  end

  @doc """
  Spends one HP or SP soul stone, in one transaction: one update of the live character, guarded on the expected
  stored count `stones`, that sets it to `stones - 1`, and the game log row `soul_stone_used`. A guard that matches
  no row is `{:error, :mismatch}` and writes nothing.
  """
  @spec use_soul_stone(stone_owner(), stone_kind(), pos_integer()) :: :ok | {:error, :mismatch | :database}
  def use_soul_stone(owner, kind, stones) when kind in [:hp, :sp] and is_integer(stones) and stones > 0 do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    column = stone_column(kind)

    result =
      transact(repo, "use_soul_stone", fn ->
        logged = %{
          account_id: owner.account_id,
          character_id: owner.character_id,
          count: 1,
          details: %{"kind" => Atom.to_string(kind), "stones_after" => stones - 1}
        }

        stone_query(owner, column, stones)
        |> repo.update_all(set: [{column, stones - 1}])
        |> stones_written(repo, :soul_stone_used, now, logged)
      end)

    with {:ok, :done} <- result, do: :ok
  end

  # one guarded row: the game log row, then done; none: the stored values differ or the character is gone
  defp stones_written({1, _}, repo, type, now, logged),
    do: with(:ok <- GameLog.write(repo, type, now, logged), do: {:ok, :done})

  defp stones_written({0, _}, _repo, _type, _now, _logged), do: {:error, :mismatch}

  defp stone_column(:hp), do: :hp_stones
  defp stone_column(:sp), do: :sp_stones

  defp stone_query(owner, column, stones) do
    from(c in Character.live(),
      where:
        c.id == ^owner.character_id and c.world_id == ^owner.world_id and c.account_id == ^owner.account_id and
          field(c, ^column) == ^stones
    )
  end

  @type cen_change :: %{expected: non_neg_integer(), new: non_neg_integer()}

  @type purchase :: %{
          owner: item_owner(),
          cen: cen_change(),
          map: String.t(),
          merchant: String.t(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          target:
            {:create, %{slot: 0..1023, upgrade: 0..255, expires_at: DateTime.t() | nil, attributes: map()}}
            | {:stack, %{key: pos_integer(), slot: integer(), lot: pos_integer()}}
        }

  @type sale :: %{
          owner: item_owner(),
          cen: cen_change(),
          map: String.t(),
          merchant: String.t(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          instance: %{key: pos_integer(), slot: integer(), lot: pos_integer()}
        }

  @doc """
  A purchase from a merchant: one transaction of guarded statements (`Persistence.ItemOperation`): the cen from its
  expected balance, then a new instance in a free inventory cell or the lot added to a stack with its expected lot,
  then one game log row `item_bought`. Returns the key of the new or grown instance. `{:error, :mismatch}` when the
  stored state differs from the expected one (nothing is written, no log line); `{:error, :database}` when the
  database failed.
  """
  @spec buy_item(purchase()) :: {:ok, pos_integer()} | {:error, :mismatch | :database}
  def buy_item(%{owner: owner, cen: cen} = purchase) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    {statement, slot, lot_after} =
      case purchase.target do
        {:create, new} ->
          fields = %{
            box: @inventory,
            slot: new.slot,
            item_id: purchase.item_id,
            lot: purchase.lot,
            upgrade: new.upgrade,
            expires_at: new.expires_at,
            attributes: new.attributes
          }

          {{:create, Map.merge(owner, fields)}, new.slot, purchase.lot}

        {:stack, s} ->
          expected = Map.merge(owner, %{key: s.key, box: @inventory, slot: s.slot, lot: s.lot})
          {{:change, expected, %{lot: s.lot + purchase.lot}}, s.slot, s.lot + purchase.lot}
      end

    log = fn keys ->
      [
        {:item_bought,
         trade_fields(purchase, item_key(purchase.target, keys), %{
           "box" => @inventory,
           "slot" => slot,
           "lot_after" => lot_after,
           "merchant" => purchase.merchant
         })}
      ]
    end

    transact(repo, "buy_item", fn ->
      case ItemOperation.run(repo, now, [cen_statement(owner, cen), statement], log) do
        {:ok, keys} -> {:ok, item_key(purchase.target, keys)}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @type buy_back :: %{
          owner: item_owner(),
          cen: cen_change(),
          map: String.t(),
          merchant: String.t(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          sold_key: pos_integer(),
          target:
            {:create,
             %{
               optional(:key) => pos_integer(),
               slot: 0..1023,
               upgrade: 0..255,
               expires_at: DateTime.t() | nil,
               attributes: map()
             }}
            | {:stack, %{key: pos_integer(), slot: integer(), lot: pos_integer()}}
        }

  @doc """
  A buy-back of a sold item: one transaction of guarded statements (`Persistence.ItemOperation`): the cen from its
  expected balance, then the instance created in a free inventory cell (under its old key when the target carries
  one) or the lot added to a stack with its expected lot, then one game log row `item_bought_back` (`details` hold
  the key the item had when it was sold, `sold_key`). Returns the key of the created or grown instance.
  `{:error, :mismatch}` when the stored state differs from the expected one (nothing is written, no log line);
  `{:error, :database}` when the database failed.
  """
  @spec buy_back_item(buy_back()) :: {:ok, pos_integer()} | {:error, :mismatch | :database}
  def buy_back_item(%{owner: owner, cen: cen} = back) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    {statement, slot, lot_after} =
      case back.target do
        {:create, new} ->
          fields = %{
            box: @inventory,
            slot: new.slot,
            item_id: back.item_id,
            lot: back.lot,
            upgrade: new.upgrade,
            expires_at: new.expires_at,
            attributes: new.attributes
          }

          fields = if Map.has_key?(new, :key), do: Map.put(fields, :key, new.key), else: fields
          {{:create, Map.merge(owner, fields)}, new.slot, back.lot}

        {:stack, s} ->
          expected = Map.merge(owner, %{key: s.key, box: @inventory, slot: s.slot, lot: s.lot})
          {{:change, expected, %{lot: s.lot + back.lot}}, s.slot, s.lot + back.lot}
      end

    log = fn keys ->
      [
        {:item_bought_back,
         trade_fields(back, item_key(back.target, keys), %{
           "box" => @inventory,
           "slot" => slot,
           "lot_after" => lot_after,
           "merchant" => back.merchant,
           "sold_key" => back.sold_key
         })}
      ]
    end

    transact(repo, "buy_back_item", fn ->
      case ItemOperation.run(repo, now, [cen_statement(owner, cen), statement], log) do
        {:ok, keys} -> {:ok, item_key(back.target, keys)}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @type used_item :: %{
          world_id: non_neg_integer(),
          account_id: pos_integer(),
          character_id: pos_integer(),
          key: pos_integer(),
          slot: integer(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          map: String.t()
        }

  @doc """
  Takes one piece of an inventory item instance (box 9) that a character used: the lot goes down by one, an
  instance of lot 1 is deleted (`Persistence.ItemOperation`, ADR 0015). The instance must still have the given key,
  owner, slot and lot, else `{:error, :mismatch}` and nothing changes. Writes one game log row `item_used` (count 1,
  `details` `{"lot_after": n}`, 0 when the instance was deleted) in the same transaction.
  """
  @spec use_item(used_item()) :: :ok | {:error, :mismatch | :database}
  def use_item(%{key: key, slot: slot, item_id: item_id, lot: lot, map: map} = used) when lot > 0 do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    owner = Map.take(used, [:world_id, :account_id, :character_id])
    expected = Map.merge(owner, %{key: key, box: @inventory, slot: slot, lot: lot})
    statement = if lot == 1, do: {:delete, expected}, else: {:change, expected, %{lot: lot - 1}}

    log = fn _created ->
      [
        {:item_used,
         %{
           account_id: owner.account_id,
           character_id: owner.character_id,
           map: map,
           item_key: key,
           item_id: item_id,
           count: 1,
           details: %{"lot_after" => lot - 1}
         }}
      ]
    end

    case transact(repo, "use_item", fn -> ItemOperation.run(repo, now, [statement], log) end) do
      {:ok, _keys} -> :ok
      {:error, reason} when reason in [:mismatch, :database] -> {:error, reason}
    end
  end

  @type new_item :: %{
          slot: non_neg_integer(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          upgrade: 0..255,
          expires_at: DateTime.t() | nil,
          attributes: %{optional(String.t()) => term()}
        }
  @type destroyed_item :: %{key: pos_integer(), slot: integer(), item_id: 0..0xFFFF, lot: pos_integer()}

  @doc """
  `&makeitem`: stores a new item instance in a free inventory cell (box 9) of the GM's own character, with one game
  log row `gm_item_created` (`actor_account_id` is the GM's account), in one transaction. An occupied cell or a
  deleted character is `{:error, :mismatch}` (no log line: the caller closes the connection with its own line).
  """
  @spec gm_create_item(item_owner(), new_item()) :: {:ok, item_instance()} | {:error, :mismatch | :database}
  def gm_create_item(owner, new) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    owner = Map.take(owner, [:world_id, :account_id, :character_id])

    transact(repo, "gm_create_item", fn ->
      statement = {:create, Map.merge(owner, Map.put(new, :box, @inventory))}

      log = fn [key] ->
        [
          {:gm_item_created,
           %{
             account_id: owner.account_id,
             character_id: owner.character_id,
             actor_account_id: owner.account_id,
             item_key: key,
             item_id: new.item_id,
             count: new.lot,
             details: %{"box" => @inventory, "slot" => new.slot}
           }}
        ]
      end

      case ItemOperation.run(repo, now, [statement], log) do
        {:ok, [key]} ->
          {:ok,
           %{
             key: key,
             box: @inventory,
             slot: new.slot,
             item_id: new.item_id,
             lot: new.lot,
             upgrade: new.upgrade,
             expires_at: truncate(new.expires_at),
             attributes: new.attributes
           }}

        {:error, :mismatch} ->
          {:error, :mismatch}

        {:error, :database} ->
          {:error, :database}
      end
    end)
  end

  defp truncate(nil), do: nil
  defp truncate(%DateTime{} = t), do: DateTime.truncate(t, :second)

  @doc """
  `&getmoney`: raises the cen of the GM's own character from `expected` by `amount`, with one game log row
  `gm_cen_added`, in one transaction. A different stored cen or a deleted character is `{:error, :mismatch}` (no log
  line). Returns the new cen.
  """
  @spec gm_add_cen(item_owner(), non_neg_integer(), pos_integer()) ::
          {:ok, non_neg_integer()} | {:error, :mismatch | :database}
  def gm_add_cen(owner, expected, amount) when is_integer(amount) and amount > 0 do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    new = expected + amount

    transact(repo, "gm_add_cen", fn ->
      statement = {:cen, %{world_id: owner.world_id, character_id: owner.character_id, expected: expected, new: new}}

      log = fn [] ->
        [
          {:gm_cen_added,
           %{
             account_id: owner.account_id,
             character_id: owner.character_id,
             actor_account_id: owner.account_id,
             cen_delta: amount,
             cen_after: new
           }}
        ]
      end

      case ItemOperation.run(repo, now, [statement], log) do
        {:ok, []} -> {:ok, new}
        {:error, :mismatch} -> {:error, :mismatch}
        {:error, :database} -> {:error, :database}
      end
    end)
  end

  @doc """
  A sale to a merchant: one transaction of guarded statements (`Persistence.ItemOperation`): the cen from its expected
  balance, then the instance with its expected lot deleted (the whole lot) or reduced (a part), then one game log row
  `item_sold`. `{:error, :mismatch}` when the stored state differs from the expected one (nothing is written, no log
  line); `{:error, :database}` when the database failed. A lot above the instance's raises `ArgumentError`.
  """
  @spec sell_item(sale()) :: :ok | {:error, :mismatch | :database}
  def sell_item(%{owner: owner, cen: cen, instance: instance} = sale) do
    if sale.lot > instance.lot, do: raise(ArgumentError, "the sold lot is above the lot of the instance")

    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    expected = Map.merge(owner, %{key: instance.key, box: @inventory, slot: instance.slot, lot: instance.lot})
    left = instance.lot - sale.lot
    statement = if left == 0, do: {:delete, expected}, else: {:change, expected, %{lot: left}}

    log = fn _keys ->
      [
        {:item_sold,
         trade_fields(sale, instance.key, %{
           "box" => @inventory,
           "slot" => instance.slot,
           "lot_left" => left,
           "merchant" => sale.merchant
         })}
      ]
    end

    result =
      transact(repo, "sell_item", fn ->
        case ItemOperation.run(repo, now, [cen_statement(owner, cen), statement], log) do
          {:ok, _keys} -> {:ok, :sold}
          {:error, reason} -> {:error, reason}
        end
      end)

    with {:ok, :sold} <- result, do: :ok
  end

  defp cen_statement(owner, cen),
    do: {:cen, %{world_id: owner.world_id, character_id: owner.character_id, expected: cen.expected, new: cen.new}}

  defp item_key({:create, _new}, [key]), do: key
  defp item_key({:stack, s}, []), do: s.key

  defp trade_fields(trade, item_key, details) do
    %{
      account_id: trade.owner.account_id,
      character_id: trade.owner.character_id,
      map: trade.map,
      item_key: item_key,
      item_id: trade.item_id,
      count: trade.lot,
      cen_delta: trade.cen.new - trade.cen.expected,
      cen_after: trade.cen.new,
      details: details
    }
  end

  @doc """
  `&cleariv`: deletes the given inventory instances (box 9) of the GM's own character, with one game log row
  `gm_item_destroyed` per instance, in one transaction (statements in key order). An instance whose key, cell or lot
  differs is `{:error, :mismatch}` and nothing is deleted (no log line). An empty list touches no database.
  """
  @spec gm_clear_inventory(item_owner(), [destroyed_item()]) :: :ok | {:error, :mismatch | :database}
  def gm_clear_inventory(_owner, []), do: :ok

  def gm_clear_inventory(owner, items) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    owner = Map.take(owner, [:world_id, :account_id, :character_id])
    items = Enum.sort_by(items, & &1.key)

    case transact(repo, "gm_clear_inventory", fn -> clear_inventory(repo, now, owner, items) end) do
      {:ok, :cleared} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp clear_inventory(repo, now, owner, items) do
    statements =
      for i <- items, do: {:delete, Map.merge(owner, %{key: i.key, box: @inventory, slot: i.slot, lot: i.lot})}

    log = fn [] ->
      for i <- items do
        {:gm_item_destroyed,
         %{
           account_id: owner.account_id,
           character_id: owner.character_id,
           actor_account_id: owner.account_id,
           item_key: i.key,
           item_id: i.item_id,
           count: i.lot,
           details: %{"box" => @inventory, "slot" => i.slot}
         }}
      end
    end

    case ItemOperation.run(repo, now, statements, log) do
      {:ok, []} -> {:ok, :cleared}
      {:error, :mismatch} -> {:error, :mismatch}
      {:error, :database} -> {:error, :database}
    end
  end

  @typedoc "Why the server removes items: an end time that has passed, or a KQ item (`Zone.Removal`)."
  @type removal :: :expired | :kq

  @doc """
  Deletes item instances that the server removes without a request (`Zone.Removal`), in one transaction with one
  game log row per instance: `item_expired` (details `box`, `slot`, `expires_at` as ISO 8601 text) for `:expired`,
  `kq_item_removed` (details `box`, `slot`) for `:kq`. The statements run in key order, each guarded by key, owner,
  box, slot and lot (an instance of the account storage, box 6, belongs to no character). An instance that differs
  from the stored row is `{:error, :mismatch}` and nothing is deleted or logged.
  """
  @spec remove_items(item_owner(), removal(), [item_instance(), ...]) :: :ok | {:error, :mismatch | :database}
  def remove_items(owner, kind, [_ | _] = instances) when kind in [:expired, :kq] do
    owner = Map.take(owner, [:world_id, :account_id, :character_id])
    instances = Enum.sort_by(instances, & &1.key)
    statements = for i <- instances, do: {:delete, expected(owner, i)}

    log = fn _keys ->
      for i <- instances, do: removal_log(owner, kind, i)
    end

    run_items("remove_items", statements, log)
  end

  defp removal_log(owner, :kq, i),
    do: {:kq_item_removed, item_log(owner, i.key, i.item_id, i.lot, %{"box" => i.box, "slot" => i.slot})}

  defp removal_log(owner, :expired, i) do
    details = %{"box" => i.box, "slot" => i.slot, "expires_at" => DateTime.to_iso8601(i.expires_at)}
    {:item_expired, item_log(owner, i.key, i.item_id, i.lot, details)}
  end

  @type save_kind :: :auto | {:leave, non_neg_integer()} | {:map_change, non_neg_integer()}

  @type saved_character :: %{
          map: String.t(),
          x: non_neg_integer(),
          y: non_neg_integer(),
          hp: non_neg_integer(),
          sp: non_neg_integer()
        }

  @doc """
  Saves the map, position, HP and SP of a character in the world (Zone) and sets its KQ date (`kq_date`, the
  last save time the character list shows) to now. A leave (`{:leave, minutes}`) and the save of a map change that
  reconnects (`{:map_change, minutes}`) also add the play minutes and set the logout time; an auto-save (`:auto`)
  does not. Only the leave writes a game log row (`world_left`); a stay that ends without a leave save gets its row
  from `record_world_lost/3`. Other columns are not touched.
  """
  @spec save_character(non_neg_integer(), pos_integer(), saved_character(), save_kind()) ::
          :ok | {:error, :not_found | :database}
  def save_character(world_id, id, saved, kind) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    # kq_date: the original's p_Char_SaveLocation sets dKQDate to the save time (db-backup); 0x0C14 shows it.
    set = [login_map: saved.map, login_x: saved.x, login_y: saved.y, hp: saved.hp, sp: saved.sp, kq_date: now]

    changes =
      case kind do
        :auto -> [set: set]
        {:leave, minutes} -> [set: [logout_at: now] ++ set, inc: [play_minutes: minutes]]
        {:map_change, minutes} -> [set: [logout_at: now] ++ set, inc: [play_minutes: minutes]]
      end

    result =
      transact(repo, "save_character", fn ->
        query = from(c in Character.live(), where: c.world_id == ^world_id and c.id == ^id)

        case repo.update_all(query, changes) do
          {1, _} -> saved(repo, query, kind, saved.map, now)
          {0, _} -> {:error, :not_found}
        end
      end)

    with {:ok, :saved} <- result, do: :ok
  end

  defp saved(_repo, _query, :auto, _map, _now), do: {:ok, :saved}
  defp saved(_repo, _query, {:map_change, _minutes}, _map, _now), do: {:ok, :saved}

  defp saved(repo, query, {:leave, minutes}, map, now) do
    if GameLog.enabled?(), do: left(repo, query, minutes, map, now), else: {:ok, :saved}
  end

  defp left(repo, query, minutes, map, now) do
    case repo.one(select(query, [c], {c.id, c.account_id})) do
      nil ->
        {:error, :not_found}

      {id, account_id} ->
        left = %{account_id: account_id, character_id: id, map: map, details: %{"play_minutes" => minutes}}
        with :ok <- GameLog.write(repo, :world_left, now, left), do: {:ok, :saved}
    end
  end

  @type lost_reason :: :entry_failed | :map_lost | :map_timeout | :not_on_map | :no_session | :ticket_dropped
  @lost_reasons [:entry_failed, :map_lost, :map_timeout, :not_on_map, :no_session, :ticket_dropped]

  @doc """
  The end of a stay in the world that no leave save ended (the entry failed after the load, the map instance was
  lost or did not answer, the map-login ticket of a map change was dropped unredeemed). Reads the account and the
  stored map (`login_map`) of the live character and writes the game log row `world_lost` with the reason in
  `details`, in one transaction. It changes no other table. With the game log switched off it does nothing. When
  the character is not found it writes its own `error` line; a database failure gets the line of every operation.
  """
  @spec record_world_lost(non_neg_integer(), pos_integer(), lost_reason()) :: :ok | {:error, :not_found | :database}
  def record_world_lost(world_id, id, reason) when reason in @lost_reasons do
    if GameLog.enabled?(), do: world_lost(world_id, id, reason), else: :ok
  end

  defp world_lost(world_id, id, reason) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    query =
      from(c in Character.live(),
        where: c.world_id == ^world_id and c.id == ^id,
        select: {c.account_id, c.login_map}
      )

    result = transact(repo, "record_world_lost", fn -> write_lost(repo, repo.one(query), id, reason, now) end)

    case result do
      {:ok, :recorded} ->
        :ok

      {:error, :not_found} = not_found ->
        Logger.error("Persistence: world_lost not written: character #{id} not found")
        not_found

      {:error, :database} = failed ->
        failed
    end
  end

  defp write_lost(_repo, nil, _id, _reason, _now), do: {:error, :not_found}

  defp write_lost(repo, {account_id, map}, id, reason, now) do
    lost = %{account_id: account_id, character_id: id, map: map, details: %{"reason" => Atom.to_string(reason)}}
    with :ok <- GameLog.write(repo, :world_lost, now, lost), do: {:ok, :recorded}
  end

  @doc """
  Renames the character in a slot of an account and world. The name is unique per world without regard to ASCII
  letter case (P02-B42 fixed).
  """
  @spec rename_character(non_neg_integer(), pos_integer(), non_neg_integer(), binary()) ::
          :ok | {:error, :not_found | :name_taken | :database}
  def rename_character(world_id, account_id, slot, name) do
    repo = Repo.active()

    result =
      transact(repo, "rename_character", fn ->
        query =
          from(c in Character.live(),
            where: c.world_id == ^world_id and c.account_id == ^account_id and c.slot == ^slot
          )

        case repo.one(query) do
          nil -> {:error, :not_found}
          character -> update_name(repo, character, name)
        end
      end)

    with {:ok, :renamed} <- result, do: :ok
  end

  @type rename_item :: %{key: pos_integer(), slot: integer(), item_id: 0..0xFFFF, lot: pos_integer()}

  @doc """
  Gives a character the rename right by a rename item of its inventory (`Zone.RenameItem`), in one transaction:
  the guarded update `rename_right = false` → `true` (with `rename_resets_relations`), then one taken from the
  instance's lot (`Persistence.ItemOperation`: deleted at lot 1, else its lot one lower, guarded by key, owner, cell
  and lot), then the game log row `rename_right_granted`. `:already_granted` when the character has the right (the
  item stays), `:not_found` for a character that is gone, `:mismatch` when the stored instance differs; every error
  rolls back.
  """
  @spec grant_rename_right(
          %{world_id: non_neg_integer(), account_id: pos_integer(), character_id: pos_integer()},
          rename_item(),
          boolean()
        ) :: :ok | {:error, :already_granted | :not_found | :mismatch | :database}
  def grant_rename_right(owner, item, resets?) when is_boolean(resets?) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))
    %{world_id: world_id, account_id: account_id, character_id: character_id} = owner

    result =
      transact(repo, "grant_rename_right", fn ->
        query =
          from(c in Character.live(),
            where: c.id == ^character_id and c.world_id == ^world_id and c.account_id == ^account_id
          )

        guarded = from(c in query, where: c.rename_right == false)

        case repo.update_all(guarded, set: [rename_right: true, rename_resets_relations: resets?]) do
          {1, _} -> take_rename_item(repo, now, owner, item, resets?)
          {0, _} -> {:error, if(repo.exists?(query), do: :already_granted, else: :not_found)}
        end
      end)

    with {:ok, :granted} <- result, do: :ok
  end

  defp take_rename_item(repo, now, owner, item, resets?) do
    owner = Map.take(owner, [:world_id, :account_id, :character_id])
    expected = Map.merge(owner, %{key: item.key, box: @inventory, slot: item.slot, lot: item.lot})

    statement =
      if item.lot == 1, do: {:delete, expected}, else: {:change, expected, %{lot: item.lot - 1}}

    fields = %{
      account_id: owner.account_id,
      character_id: owner.character_id,
      item_key: item.key,
      item_id: item.item_id,
      count: 1,
      details: %{
        "box" => @inventory,
        "slot" => item.slot,
        "lot_after" => item.lot - 1,
        "resets_relations" => resets?
      }
    }

    case ItemOperation.run(repo, now, [statement], fn _created -> [{:rename_right_granted, fields}] end) do
      {:ok, _keys} -> {:ok, :granted}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Renames the character in a slot by its rename right (`0xB409`), in one transaction: one guarded update
  (`WHERE id = ? AND rename_right = TRUE`) sets the name and clears `rename_right` and `rename_resets_relations`,
  then the game log row `character_renamed` (names as lower-case hex of their bytes). `:no_right` without the
  right, `:not_found` for an empty slot, `:name_taken` for the name of another live character of the world
  (without regard to ASCII letter case) and for a name byte-equal to the current one; the right stays on every
  error.
  """
  @spec rename_character_by_right(non_neg_integer(), pos_integer(), non_neg_integer(), binary()) ::
          :ok | {:error, :not_found | :no_right | :name_taken | :database}
  def rename_character_by_right(world_id, account_id, slot, name) do
    repo = Repo.active()
    now = DateTime.from_unix!(Clock.system_time(:second))

    result =
      transact(repo, "rename_character_by_right", fn ->
        query =
          from(c in Character.live(),
            where: c.world_id == ^world_id and c.account_id == ^account_id and c.slot == ^slot
          )

        case repo.one(query) do
          nil -> {:error, :not_found}
          %Character{rename_right: false} -> {:error, :no_right}
          %Character{name: ^name} -> {:error, :name_taken}
          %Character{} = character -> rename_by_right(repo, now, character, name)
        end
      end)

    with {:ok, :renamed} <- result, do: :ok
  end

  defp rename_by_right(repo, now, character, name) do
    changeset =
      character
      |> Ecto.Changeset.change(
        name: name,
        name_key: Character.name_key(name),
        rename_right: false,
        rename_resets_relations: false
      )
      |> Ecto.Changeset.unique_constraint(:name_key, name: :characters_world_id_name_key_index)
      # the guard: the UPDATE is `WHERE id = ? AND rename_right = TRUE`; a row without the right is stale
      |> Map.put(:filters, %{rename_right: true})

    case repo.update(changeset, stale_error_field: :id) do
      {:ok, _character} ->
        renamed = %{
          account_id: character.account_id,
          character_id: character.id,
          details: %{
            "slot" => character.slot,
            "old_name" => Base.encode16(character.name, case: :lower),
            "new_name" => Base.encode16(name, case: :lower),
            "resets_relations" => character.rename_resets_relations
          }
        }

        with :ok <- GameLog.write(repo, :character_renamed, now, renamed), do: {:ok, :renamed}

      # Leaves the transaction: on PostgreSQL a failed statement aborts it.
      {:error, %{errors: errors}} ->
        {:error, if(Keyword.has_key?(errors, :name_key), do: :name_taken, else: :no_right)}
    end
  end

  @type placement :: %{name: binary(), map: String.t(), x: non_neg_integer(), y: non_neg_integer()}

  @doc """
  Sets the stored map and position of the named characters of a world (names without regard to ASCII letter case).
  All or nothing: an unknown name leaves every character as it was. For characters that are not in the world: a
  character in the world overwrites the values when it is saved.
  """
  @spec place_characters(non_neg_integer(), [placement()]) :: :ok | {:error, {:no_character, binary()} | :database}
  def place_characters(world_id, entries) do
    repo = Repo.active()
    entries = Enum.sort_by(entries, &Character.name_key(&1.name))

    result =
      transact(repo, "place_characters", fn ->
        case Enum.find(entries, &(not place(repo, world_id, &1))) do
          nil -> {:ok, :placed}
          # Leaves the transaction at the first unknown name; the rollback undoes the others.
          entry -> {:error, {:no_character, entry.name}}
        end
      end)

    with {:ok, :placed} <- result, do: :ok
  end

  @doc """
  Sets the admin level of the named character of a world (name without regard to ASCII letter case). Only the
  database changes: a character in the world keeps its old level until its next login.
  """
  @spec set_admin_level(non_neg_integer(), binary(), 0..255) :: :ok | {:error, :unknown | :database}
  def set_admin_level(world_id, name, level) when level in 0..255 do
    repo = Repo.active()
    key = Character.name_key(name)

    result =
      transact(repo, "set_admin_level", fn ->
        query = from(c in Character.live(), where: c.world_id == ^world_id and c.name_key == ^key)

        case repo.update_all(query, set: [admin_level: level]) do
          {1, _} -> {:ok, :set}
          {0, _} -> {:error, :unknown}
        end
      end)

    with {:ok, :set} <- result, do: :ok
  end

  defp place(repo, world_id, entry) do
    key = Character.name_key(entry.name)
    query = from(c in Character.live(), where: c.world_id == ^world_id and c.name_key == ^key)
    {count, _} = repo.update_all(query, set: [login_map: entry.map, login_x: entry.x, login_y: entry.y])
    count == 1
  end

  defp update_name(repo, character, name) do
    changeset =
      character
      |> Ecto.Changeset.change(name: name, name_key: Character.name_key(name))
      |> Ecto.Changeset.unique_constraint(:name_key, name: :characters_world_id_name_key_index)

    # stale_error_field: a row deleted since the read is a refusal, not a crash
    case repo.update(changeset, stale_error_field: :id) do
      {:ok, _character} ->
        {:ok, :renamed}

      # Leaves the transaction: on PostgreSQL a failed statement aborts it.
      {:error, %{errors: errors}} ->
        {:error, if(Keyword.has_key?(errors, :name_key), do: :name_taken, else: :not_found)}
    end
  end

  @spec create_account(binary(), binary()) :: {:ok, pos_integer()} | {:error, :invalid_name | :name_taken | :database}
  def create_account(name, password) do
    with true <- Account.valid_name?(name),
         {:ok, key} <- Account.name_key(name) do
      {hash, salt, iterations} = Password.hash(password)

      fields = [
        name: name,
        name_key: key,
        password_hash: hash,
        password_salt: salt,
        password_iterations: iterations
      ]

      repo = Repo.active()
      transact(repo, "create_account", fn -> insert(repo, fields) end)
    else
      _ -> {:error, :invalid_name}
    end
  end

  defp insert(repo, fields) do
    changeset = %Account{} |> Ecto.Changeset.change(fields) |> Ecto.Changeset.unique_constraint(:name_key)

    case repo.insert(changeset) do
      {:ok, account} -> {:ok, account.id}
      # Leaves the transaction: on PostgreSQL a failed statement aborts it.
      {:error, _changeset} -> {:error, :name_taken}
    end
  end

  @spec check_login(binary(), binary()) ::
          {:ok, pos_integer()} | {:error, :unknown | :wrong_password | :blocked | :not_login_able | :database}
  def check_login(name, password) do
    repo = Repo.active()

    case transact(repo, "check_login", fn -> {:ok, find(repo, name)} end) do
      # Hashing stays outside the transaction: it would hold the SQLite write lock or a pool connection.
      {:ok, account} -> verify(account, password)
      {:error, :database} -> {:error, :database}
    end
  end

  # A database failure raises inside repo.transact; callers get a value so that no caller crashes with a password in scope.
  defp transact(repo, operation, fun) do
    repo.transact(fun)
  rescue
    e in [DBConnection.ConnectionError, Postgrex.Error, Exqlite.Error] ->
      Logger.error("Persistence: the database failed in #{operation}: #{inspect(e.__struct__)} #{Exception.message(e)}")
      {:error, :database}
  end

  defp find(repo, name) do
    with {:ok, key} <- Account.name_key(name) do
      repo.one(from(a in Account, where: a.name_key == ^key))
    end
  end

  defp verify(%Account{} = account, password) do
    verified? = Password.verify?(password, account.password_hash, account.password_salt, account.password_iterations)

    cond do
      not verified? -> {:error, :wrong_password}
      account.blocked -> {:error, :blocked}
      not account.login_able -> {:error, :not_login_able}
      true -> {:ok, account.id}
    end
  end

  defp verify(_none, password) do
    # An unknown name costs the same time as a known one.
    _ = Password.verify?(password, <<0::256>>, <<0::128>>, Application.get_env(:pinata, :password_iterations, 600_000))
    {:error, :unknown}
  end

  @doc "Bans or unbans an account. A blocked account gets `:blocked` from `check_login/2` (client: \"The ID has been blocked.\")."
  @spec set_blocked(binary(), boolean()) :: :ok | {:error, :unknown}
  def set_blocked(name, value) when is_boolean(value), do: set(name, blocked: value)

  @doc "Lets an account in or keeps it out without banning it. `false` gives `:not_login_able` from `check_login/2` (client: \"The World Servers are down for maintenance.\")."
  @spec set_login_able(binary(), boolean()) :: :ok | {:error, :unknown}
  def set_login_able(name, value) when is_boolean(value), do: set(name, login_able: value)

  defp set(name, changes) do
    case Account.name_key(name) do
      {:ok, key} ->
        repo = Repo.active()
        {:ok, result} = repo.transact(fn -> {:ok, guarded_update(repo, key, changes)} end)
        result

      :error ->
        {:error, :unknown}
    end
  end

  defp guarded_update(repo, key, changes) do
    case repo.update_all(from(a in Account, where: a.name_key == ^key), set: changes) do
      {1, _} -> :ok
      {0, _} -> {:error, :unknown}
    end
  end
end
