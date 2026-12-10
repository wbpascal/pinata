defmodule Zone.Equip do
  @moduledoc """
  Wearing and taking off items on the Zone connection (flow: `docs/technical/flows/equipment.md`):
  `0x300F NC_ITEM_EQUIP_REQ {slot}`, `0x3010 NC_ITEM_RINGEQUIP_REQ {slot, equip}` and
  `0x3012 NC_ITEM_UNEQUIP_REQ {slotequip, slotinven}` (`sp_NC_ITEM_EQUIP_REQ` @ FUN_0052b8d0,
  `sp_NC_ITEM_RINGEQUIP_REQ` @ FUN_0052c5b0, `sp_NC_ITEM_UNEQUIP_REQ` @ FUN_0053a990; Z04 §5, Z05 §1.5 and §5.1,
  Z18 §4.2, capture-validation §7.6.1 and §31.6; issue 162).

  `Zone.Equip` is a flow module (`Zone.Flow`, tag `:equip`, rule: `docs/technical/flow-modules.md`). It owns the
  state field `items` of `Zone.Handler`: `packet/2` hands the request with the item state to `perform/1`, which
  reads the live player (level and class), decides with `plan_equip/4`, `plan_ring/5` or `plan_unequip/3`, makes the
  one `Persistence` call (`Persistence.change_equipment/3`, one transaction: the item, the replaced piece, every
  conflicting piece, the bind, one game log row `item_moved` per instance that changes box) and gives the map
  instance the new equipment look (`Zone.Presence.equip/3`), which sends one brief per changed slot to the players
  in sight, none to the wearer. `result/2` replaces the item state and sends the answer.

  ## Checks of `0x300F`, in this order (`plan_equip/4`)

  | Check | Refusal | Code |
  |---|---|---|
  | step `:loading` | not in the world | `0x282` |
  | slot ≥ 192, empty cell | no item | `0x283` |
  | unknown item or unreadable instance in the cell | no info | `0x284` |
  | `UseClass` row missing or forbids the class | class | `0x285` |
  | level below `DemandLv` minus the option 13 of the attribute | level | `0x285` |
  | no `ItemServerEquipTypeInfo` row, or no slot with a 1 | no slot | `0x283` |
  | dangling `BT_Inx` (assumption: like a dangling `UseClass`, issue 160 point 6) | class | `0x285` |
  | the weapon skin and two-hand rules (below) | skin | `0x293` |
  | an unknown or unreadable occupant of the target slot or of a slot the item covers | no info | `0x284` |
  | fewer free inventory cells than pieces that must come off | full | `0x28e` |

  The slot is the first slot with a 1 in the table row whose equipment cell is empty, else the first slot with a
  1 (`eec_EquipLocation` @ FUN_00460ff0). The piece in the target slot goes to the cell of the item. Every slot with
  a 2 in the row that is worn comes off (`eec_ConflictWithNewEquip` @ FUN_004611c0), then every other worn piece
  whose own row has a 2 in the target slot or has no row (`eec_ConflictWithOldEquip` @ FUN_00461360); each goes
  to the next free inventory cell, in ascending slot order. Nothing is written when a cell is missing (`0x28e`).

  The weapon skin rules (`0x293`): a shield (slot 10) needs slot 13 empty or one-handed; a skin shield (slot 29)
  needs slots 13 and 12 empty or one-handed; a two-handed skin weapon (slot 13) needs slots 10 and 29 empty; a
  two-handed weapon (slot 12) needs slot 29 empty; a weapon with a `WeaponType` other than 0 or 16 in slots 10 to
  13 needs the weapon of the paired slot (`10: 11, 13`, `11: 10, 12`, `12: 13, 11`, `13: 12, 10`; the first
  occupied) to have the same `WeaponType` and the same `TwoHand`, or none of its own.

  `0x3010` (`plan_ring/5`): the same checks without the level reduction, the slot must be 15 or 16 and the item of
  `ItemInfo.Type` `:equ`, else `0x283`; the item goes to the finger the client named (`equip`, 15 or 16, else
  `0x283`) and nothing else comes off. `0x3012` (`plan_unequip/3`): slotequip ≥ 30 or slotinven ≥ 48 `0x2c2`
  (as the 2016 binary; step `:loading` also `0x2c2`), an empty equipment slot or an occupied inventory cell
  `0x2c4`; the refusal answers `0x3013`, every refusal of the other two `0x3011`.

  Decisions: an unknown or unreadable occupant (`:unknown`, `:invalid` of `Zone.Items`) in the cell of the request
  or in the target or covered slots refuses with `0x284`, in the scan of the worn pieces that cover the new slot it
  is skipped, for the weapon skin rule it counts as occupied and not one-handed, and an unequip of it answers
  `0x2c4`. The original's lock codes (`0x282` for a locked cell, `0x292`) cannot occur here: there are no locks.
  The original binds at request time and keeps the flag when the equip fails afterwards; Pinata binds an item
  (`PutOnBelonged` 1, not yet bound) in the transaction of the first successful equip and never on a refusal.

  ## Answers

  Success sends, in this order: for each piece that comes off `0x3001` (its new inventory cell) and `0x3002` (the
  emptied equipment slot), then `0x3002` (the new content of the target slot) and `0x3001` (the item's old cell:
  the replaced piece or empty), then `0x3011 {0x281}`. An unequip sends `0x3002` (empty slot), `0x3001` (the item in
  its inventory cell), then `0x3011 {0x281}` as well (Z05-B2 kept: the original's success code `0x2c1` of `0x3013`
  is never sent). The wearer gets no brief. A refusal writes one `debug` line
  (`equip refused: character <id>, <reason>`, `unequip refused: …`) and keeps the connection open. A stored
  instance that differs from the item state or a database failure closes the connection with one `error` line and
  sends nothing. A player found off the map before the write drops the request with one `debug` line
  (`equip dropped: not on the map`); after the write a lost or silent map instance closes the connection (the change
  is stored, the next map login reads it).

  ## Not built

  Side effects of the original that wait for their milestone (`docs/roadmap.md`): the abort of a cast (4), the save
  of the weapon title (6), the stop of a bash (4), the dismount (9), the auto-pick switch off (9), the set item
  check (4), the view slots, the GM preview `&vie` (7), the abstate match (4), the decoration check (4), the `0x1035`
  after a change (4) and the mini-monster equip `0x3050` (9; known to `Net.Connection`, dropped with a `debug`
  line). Dropping a worn item is not built either (`Zone.Drop`).
  """

  @behaviour Zone.Flow

  alias GameData.ItemServerEquipTypeInfo, as: SlotTable
  alias Proto.Packets.ItemEquipAck
  alias Proto.Packets.ItemEquipReq
  alias Proto.Packets.ItemRingequipReq
  alias Proto.Packets.ItemUnequipAck
  alias Proto.Packets.ItemUnequipReq
  alias Zone.Items
  alias Zone.Items.Instance

  @inventory 9
  @equipment 8
  @usable 48
  @size 192
  @equip_slots 30
  @ring_slots [15, 16]
  # the weapon type of no weapon and of the invincible hammer: no skin rule
  @free_weapon_types [0, 16]
  # the paired weapon slots of the skin rule: first the slot whose weapon counts, then the second
  @pairs %{10 => {11, 13}, 11 => {10, 12}, 12 => {13, 11}, 13 => {12, 10}}

  @type ask ::
          {:equip, slot :: 0..255}
          | {:ring, slot :: 0..255, equip :: 0..255}
          | {:unequip, equip :: 0..255, slot :: 0..255}
  @type reason ::
          :not_in_world
          | :no_item
          | :no_info
          | :class
          | :level
          | :no_slot
          | :not_a_ring
          | :skin
          | :full
          | :range
          | :empty
          | :occupied
  @typedoc "What a request does: the instance of the request, its target cell and the pieces that move with it."
  @type plan :: %{
          item: Instance.t(),
          to: Items.cell(),
          bind?: boolean(),
          replaced: :none | Instance.t(),
          conflicts: [{Instance.t(), Items.cell()}]
        }
  @type request :: {Zone.Presence.t(), Items.t(), ask()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | :not_on_map
          | {:refused, ask(), reason()}
          | {:done, plan()}
          | {:failed, character_id :: pos_integer(), :mismatch | :database}

  @doc "The check of a `0x300F`, `0x3010` or `0x3012`; the handler lets through `:loading` and `:in_world`."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{step: :loading, items: %Items{}} = state, packet),
    do: {state, refuse(state, ask(packet), :not_in_world)}

  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Items{} = items} = state,
        packet
      ),
      do: {state, [{:perform, {:equip, {p, items, ask(packet)}}}]}

  defp ask(%ItemEquipReq{slot: slot}), do: {:equip, slot}
  defp ask(%ItemRingequipReq{slot: slot, equip: equip}), do: {:ring, slot, equip}
  defp ask(%ItemUnequipReq{equip: equip, slot: slot}), do: {:unequip, equip, slot}

  # ---- the decisions ---------------------------------------------------------------------------------------

  @doc """
  The plan of a `0x300F` for a character of this level and class against the item state, or the reason of the
  refusal; the checks are the table of the moduledoc, in its order. Pure.
  """
  @spec plan_equip(Items.t(), integer(), integer(), integer()) :: {:ok, plan()} | {:error, reason()}
  def plan_equip(%Items{} = items, level, class, slot) do
    with :ok <- inventory_slot(slot),
         {:ok, item, info, server} <- inventory_item(items, slot),
         :ok <- class_allowed(info, class),
         :ok <- level_allowed(info, level, reduction(item)),
         {:ok, row} <- slot_row(server),
         {:ok, target} <- choose_slot(items, row),
         {:ok, bind?} <- bind(item, info),
         :ok <- skin_rules(items, info, target),
         {:ok, replaced} <- replaced(items, target),
         {:ok, conflicts} <- conflicts(items, row, target),
         {:ok, cells} <- free_cells(items, length(conflicts)) do
      {:ok,
       %{
         item: item,
         to: {@equipment, target},
         bind?: bind?,
         replaced: replaced,
         conflicts: Enum.zip(conflicts, Enum.map(cells, &{@inventory, &1}))
       }}
    end
  end

  @doc "The plan of a `0x3010` onto the finger slot `equip`: as `plan_equip/4` without the level reduction and the conflicts. Pure."
  @spec plan_ring(Items.t(), integer(), integer(), integer(), integer()) :: {:ok, plan()} | {:error, reason()}
  def plan_ring(%Items{} = items, level, class, slot, equip) do
    with :ok <- inventory_slot(slot),
         :ok <- ring_slot(equip),
         {:ok, item, info, server} <- inventory_item(items, slot),
         :ok <- class_allowed(info, class),
         :ok <- level_allowed(info, level, 0),
         {:ok, row} <- slot_row(server),
         {:ok, chosen} <- choose_slot(items, row),
         {:ok, bind?} <- bind(item, info),
         :ok <- ring(info, chosen),
         {:ok, replaced} <- replaced(items, equip) do
      {:ok, %{item: item, to: {@equipment, equip}, bind?: bind?, replaced: replaced, conflicts: []}}
    end
  end

  @doc "The plan of a `0x3012` that takes the worn item of slot `equip` into the empty inventory cell `slot`. Pure."
  @spec plan_unequip(Items.t(), integer(), integer()) :: {:ok, plan()} | {:error, reason()}
  def plan_unequip(%Items{} = items, equip, slot) do
    with :ok <- unequip_range(equip, slot),
         {:ok, item} <- worn(items, equip),
         :ok <- free_inventory_cell(items, slot) do
      {:ok, %{item: item, to: {@inventory, slot}, bind?: false, replaced: :none, conflicts: []}}
    end
  end

  defp inventory_slot(slot) when slot < @size, do: :ok
  defp inventory_slot(_slot), do: {:error, :no_item}

  defp ring_slot(equip) when equip in @ring_slots, do: :ok
  defp ring_slot(_equip), do: {:error, :not_a_ring}

  defp inventory_item(items, slot) do
    case Items.fetch(items, @inventory, slot) do
      {:ok, item} ->
        {:ok, {info, server}} = GameData.item(item.item_id)
        {:ok, item, info, server}

      {:error, :empty} ->
        {:error, :no_item}

      {:error, reason} when reason in [:unknown, :invalid] ->
        {:error, :no_info}
    end
  end

  defp class_allowed(info, class) do
    case GameData.follow(info, :use_class) do
      {:ok, row} -> if GameData.UseClassTypeInfo.allows?(row, class), do: :ok, else: {:error, :class}
      :error -> {:error, :class}
    end
  end

  # the reduction of the random option 13 of the attribute
  defp reduction(%Instance{attr: attr}) do
    attr
    |> Map.get(:options, [])
    |> Enum.find_value(0, fn {type, value} -> if type == 13, do: value end)
  end

  defp level_allowed(info, level, reduce) do
    if reduce < info.demand_lv and level < info.demand_lv - reduce, do: {:error, :level}, else: :ok
  end

  defp slot_row(server) do
    case GameData.fetch(SlotTable, server.iset_index) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, :no_slot}
    end
  end

  # eec_EquipLocation: the first slot with a 1 whose cell is empty, else the first slot with a 1
  defp choose_slot(items, row) do
    case Enum.filter(SlotTable.slots(), &(SlotTable.mark(row, &1) == 1)) do
      [] -> {:error, :no_slot}
      [first | _] = slots -> {:ok, Enum.find(slots, first, &(Items.fetch(items, @equipment, &1) == {:error, :empty}))}
    end
  end

  # a dangling BT_Inx refuses like a dangling UseClass; an attribute without the bound flag cannot bind
  defp bind(item, info) do
    case GameData.follow(info, :bt_inx) do
      {:ok, row} -> {:ok, row.put_on_belonged == 1 and Map.get(item.attr, :bound, true) == false}
      :error -> {:error, :class}
    end
  end

  defp ring(info, slot) do
    if slot in @ring_slots and info.type == :equ, do: :ok, else: {:error, :not_a_ring}
  end

  defp skin_rules(items, info, slot) do
    if hand_rule?(items, info.two_hand != 0, slot) and skin_matches?(items, info, slot),
      do: :ok,
      else: {:error, :skin}
  end

  defp hand_rule?(items, _two_handed?, 10), do: light?(items, 13)
  defp hand_rule?(items, _two_handed?, 29), do: light?(items, 13) and light?(items, 12)
  defp hand_rule?(items, true, 13), do: empty?(items, 10) and empty?(items, 29)
  defp hand_rule?(items, true, 12), do: empty?(items, 29)
  defp hand_rule?(_items, _two_handed?, _slot), do: true

  defp skin_matches?(items, info, slot) do
    case Map.fetch(@pairs, slot) do
      {:ok, {first, second}} when info.weapon_type not in @free_weapon_types ->
        case Items.fetch(items, @equipment, first) do
          {:error, :empty} -> skin_matches_cell?(Items.fetch(items, @equipment, second), info)
          other -> skin_matches_cell?(other, info)
        end

      _no_rule ->
        true
    end
  end

  defp skin_matches_cell?({:ok, %Instance{item_id: id}}, info) do
    {:ok, {other, _server}} = GameData.item(id)

    other.weapon_type in @free_weapon_types or
      (other.weapon_type == info.weapon_type and other.two_hand == info.two_hand)
  end

  defp skin_matches_cell?({:error, _empty_or_skipped}, _info), do: true

  defp empty?(items, slot), do: Items.fetch(items, @equipment, slot) == {:error, :empty}

  # empty or one-handed; a skipped occupant counts as not one-handed
  defp light?(items, slot) do
    case Items.fetch(items, @equipment, slot) do
      {:error, :empty} ->
        true

      {:ok, %Instance{item_id: id}} ->
        {:ok, {info, _server}} = GameData.item(id)
        info.two_hand == 0

      {:error, reason} when reason in [:unknown, :invalid] ->
        false
    end
  end

  defp replaced(items, slot) do
    case Items.fetch(items, @equipment, slot) do
      {:ok, instance} -> {:ok, instance}
      {:error, :empty} -> {:ok, :none}
      {:error, reason} when reason in [:unknown, :invalid] -> {:error, :no_info}
    end
  end

  # the worn pieces that must come off: eec_ConflictWithNewEquip, then eec_ConflictWithOldEquip
  defp conflicts(items, row, target) do
    with {:ok, covered} <- covered(items, row) do
      worn = for w <- Items.instances(items, @equipment), w.slot != target, w not in covered, do: w
      {:ok, covered ++ Enum.filter(worn, &covers?(&1, target))}
    end
  end

  defp covered(items, row) do
    SlotTable.slots()
    |> Enum.filter(&(SlotTable.mark(row, &1) == 2))
    |> Enum.reduce_while({:ok, []}, fn slot, {:ok, acc} ->
      case Items.fetch(items, @equipment, slot) do
        {:ok, instance} -> {:cont, {:ok, acc ++ [instance]}}
        {:error, :empty} -> {:cont, {:ok, acc}}
        {:error, reason} when reason in [:unknown, :invalid] -> {:halt, {:error, :no_info}}
      end
    end)
  end

  # a worn piece comes off when its own row has a 2 in the target slot or no row
  defp covers?(%Instance{item_id: id}, target) do
    {:ok, {_info, server}} = GameData.item(id)

    case GameData.fetch(SlotTable, server.iset_index) do
      {:ok, row} -> SlotTable.mark(row, target) == 2
      :error -> true
    end
  end

  defp free_cells(items, count) do
    free = for slot <- 0..(@usable - 1), Items.fetch(items, @inventory, slot) == {:error, :empty}, do: slot
    if length(free) >= count, do: {:ok, Enum.take(free, count)}, else: {:error, :full}
  end

  defp unequip_range(equip, slot) when equip < @equip_slots and slot < @usable, do: :ok
  defp unequip_range(_equip, _slot), do: {:error, :range}

  defp worn(items, equip) do
    case Items.fetch(items, @equipment, equip) do
      {:ok, item} -> {:ok, item}
      {:error, reason} when reason in [:empty, :unknown, :invalid] -> {:error, :empty}
    end
  end

  defp free_inventory_cell(items, slot) do
    case Items.fetch(items, @inventory, slot) do
      {:error, :empty} -> :ok
      {:ok, _instance} -> {:error, :occupied}
      {:error, reason} when reason in [:unknown, :invalid] -> {:error, :occupied}
    end
  end

  # ---- the effect of a plan --------------------------------------------------------------------------------

  @doc """
  The pure effect of a plan: the new item state, the packets for the wearer without the answer (in the captured
  order) and the changed slots of the equipment look for the briefs (`Zone.Equipment.change/0`).
  """
  @spec applied(Items.t(), plan()) :: {Items.t(), [struct()], [Zone.Equipment.change()]}
  def applied(%Items{} = items, %{item: %Instance{box: @equipment} = item, to: {@inventory, slot}}) do
    moved = %{item | box: @inventory, slot: slot}
    new_items = items |> Items.delete(@equipment, item.slot) |> Items.put(moved)

    sends = [
      Items.equip_change(item.slot, {@inventory, slot}, :empty),
      Items.cell_change({@inventory, slot}, {@equipment, item.slot}, moved)
    ]

    {new_items, sends, [{item.slot, :empty}]}
  end

  def applied(%Items{} = items, %{item: %Instance{box: @inventory} = item, to: {@equipment, slot}} = plan) do
    worn =
      if plan.bind?,
        do: %{item | box: @equipment, slot: slot, attr: %{item.attr | bound: true}},
        else: %{item | box: @equipment, slot: slot}

    {replaced, home} = replaced_home(plan.replaced, item)
    off = for {c, {_box, free} = cell} <- plan.conflicts, do: {c, cell, %{c | box: @inventory, slot: free}}

    removed = [{@inventory, item.slot}, {@equipment, slot} | for({c, _cell, _moved} <- off, do: {@equipment, c.slot})]
    cleared = Enum.reduce(removed, items, fn {box, s}, acc -> Items.delete(acc, box, s) end)
    placed = [worn] ++ home ++ for({_c, _cell, moved} <- off, do: moved)
    new_items = Enum.reduce(placed, cleared, &Items.put(&2, &1))

    sends =
      Enum.flat_map(off, fn {c, cell, moved} ->
        [Items.cell_change(cell, {@equipment, c.slot}, moved), Items.equip_change(c.slot, cell, :empty)]
      end) ++
        [
          Items.equip_change(slot, {@inventory, item.slot}, worn),
          Items.cell_change({@inventory, item.slot}, {@equipment, slot}, replaced)
        ]

    changes =
      for({c, _cell, _moved} <- off, do: {c.slot, :empty}) ++ [{slot, %{item_id: worn.item_id, upgrade: worn.upgrade}}]

    {new_items, sends, changes}
  end

  # the replaced piece goes to the cell of the item: its new content for the 0x3001, and the instance to put there
  defp replaced_home(:none, _item), do: {:empty, []}

  defp replaced_home(%Instance{} = replaced, item) do
    moved = %{replaced | box: @inventory, slot: item.slot}
    {moved, [moved]}
  end

  # ---- the effect ------------------------------------------------------------------------------------------

  @doc "Runs a request in the connection process: the live player, the plan, the one `Persistence` call, the look."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({%Zone.Presence{} = p, %Items{} = items, {:unequip, equip, slot} = ask}),
    do: store(p, items, ask, plan_unequip(items, equip, slot))

  def perform({%Zone.Presence{} = p, %Items{} = items, ask}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{character: %{level: level, class: class}}} ->
        store(p, items, ask, plan(items, ask, level, class))

      {:error, :not_on_map} ->
        :not_on_map

      {:error, :map_lost} = lost ->
        lost

      {:error, :map_timeout} = timeout ->
        timeout
    end
  end

  defp plan(items, {:equip, slot}, level, class), do: plan_equip(items, level, class, slot)
  defp plan(items, {:ring, slot, equip}, level, class), do: plan_ring(items, level, class, slot, equip)

  defp store(_p, _items, ask, {:error, reason}), do: {:refused, ask, reason}

  defp store(p, items, _ask, {:ok, plan}) do
    case Persistence.change_equipment(items.owner, moves(plan), bind(plan)) do
      :ok ->
        {new_items, _sends, changes} = applied(items, plan)
        look(p, plan, Items.equipment(new_items), changes)

      {:error, reason} ->
        {:failed, items.owner.character_id, reason}
    end
  end

  # the change is stored: a lost or silent map instance closes the connection, the next map login reads it
  defp look(p, plan, equipment, changes) do
    case Zone.Presence.equip(p, equipment, changes) do
      :ok -> {:done, plan}
      {:error, :not_on_map} -> {:done, plan}
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  defp moves(plan) do
    item = move(plan.item, plan.to)

    replaced =
      case plan.replaced do
        :none -> []
        %Instance{} = r -> [move(r, {plan.item.box, plan.item.slot})]
      end

    [item | replaced ++ for({c, cell} <- plan.conflicts, do: move(c, cell))]
  end

  defp move(%Instance{} = instance, to),
    do: %{held: Map.take(instance, [:key, :box, :slot, :lot]), item_id: instance.item_id, to: to}

  defp bind(%{bind?: false}), do: :none

  defp bind(%{bind?: true, item: item}),
    do: {item.key, Items.stored(%{item | attr: %{item.attr | bound: true}}).attributes}

  @doc "The answer to the result of a request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler answers them)."
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(%Zone.Handler{items: %Items{} = items} = state, {:done, plan}) do
    {new_items, sends, _changes} = applied(items, plan)

    # Z05-B2 kept: an unequip also answers 0x3011 {0x281}
    {%{state | items: new_items}, for(p <- sends ++ [%ItemEquipAck{error: 0x281}], do: {:send, p})}
  end

  def result(state, {:refused, ask, reason}), do: {state, refuse(state, ask, reason)}
  def result(state, :not_on_map), do: {state, [{:log, :debug, "equip dropped: not on the map"}]}

  def result(state, {:failed, id, :mismatch}),
    do:
      {state,
       [{:close, :error, "equipment change failed: character #{id}, the stored items differ from the item state"}]}

  def result(state, {:failed, id, :database}),
    do: {state, [{:close, :error, "equipment change failed: character #{id}, database failure"}]}

  defp refuse(%Zone.Handler{items: %Items{owner: owner}}, ask, reason) do
    [
      {:log, :debug, "#{verb(ask)} refused: character #{owner.character_id}, #{text(reason)}"},
      {:send, ack(ask, reason)}
    ]
  end

  defp verb({:unequip, _equip, _slot}), do: "unequip"
  defp verb({:equip, _slot}), do: "equip"
  defp verb({:ring, _slot, _equip}), do: "equip"

  defp ack({:unequip, _equip, _slot}, reason), do: %ItemUnequipAck{error: unequip_code(reason)}
  defp ack({:equip, _slot}, reason), do: %ItemEquipAck{error: code(reason)}
  defp ack({:ring, _slot, _equip}, reason), do: %ItemEquipAck{error: code(reason)}

  defp unequip_code(:not_in_world), do: 0x2C2
  defp unequip_code(:range), do: 0x2C2
  defp unequip_code(:empty), do: 0x2C4
  defp unequip_code(:occupied), do: 0x2C4

  defp code(:not_in_world), do: 0x282
  defp code(:no_item), do: 0x283
  defp code(:no_slot), do: 0x283
  defp code(:not_a_ring), do: 0x283
  defp code(:no_info), do: 0x284
  defp code(:class), do: 0x285
  defp code(:level), do: 0x285
  defp code(:full), do: 0x28E
  defp code(:skin), do: 0x293

  defp text(:not_in_world), do: "not in the world"
  defp text(:no_item), do: "no item in the slot"
  defp text(:no_info), do: "the item or a worn piece is unknown or unreadable"
  defp text(:class), do: "the class may not wear the item"
  defp text(:level), do: "the level is too low"
  defp text(:no_slot), do: "the item has no equipment slot"
  defp text(:not_a_ring), do: "not a ring or not a ring slot"
  defp text(:skin), do: "the weapon skin or the two-handed weapon does not fit"
  defp text(:full), do: "no free inventory slot for a piece that must come off"
  defp text(:range), do: "slot out of range"
  defp text(:empty), do: "no item in the equipment slot"
  defp text(:occupied), do: "the inventory slot is occupied"
end
