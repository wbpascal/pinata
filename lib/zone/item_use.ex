defmodule Zone.ItemUse do
  @moduledoc """
  Item use on the Zone connection (flow: `docs/technical/flows/item-use.md`): the request `0x3015 {slot, box}`, its
  answer `0x3016 {error, item, box}`, the completion `0x301A` and the abort `0x3019` (Z04 §6.1, §6.2).

  `Zone.ItemUse` is a flow module (`Zone.Flow`, tag `:item_use`, rule: `docs/technical/flow-modules.md`), the first
  item flow. It owns the state fields `items` (one piece less after a use) and `cooldowns` of `Zone.Handler`.

  The checks keep the order of the original (`sp_NC_ITEM_USE_REQ` @ FUN_005416b0, then `sp_ItemUseReq_Inven` @
  FUN_0053f5e0; `check/5`), each refusal answers `0x3016` with its code and the connection stays open:

  | Check | Code |
  |---|---|
  | `FieldList.CanItem` of the player's map is 0 | `0x710` |
  | box not 8 or 9; slot above 29 in box 8 | `0x702` (item `0xFFFF`) |
  | empty cell, unknown item, unreadable instance | `0x703` (item `0xFFFF`) |
  | level below `ItemInfo.DemandLv` | `0x708` |
  | lot above `ItemInfo.MaxLot` | `0x702` |
  | box 8 (the equipment has no item action) | `0x722` |
  | `ItemInfo.Type` not EXH | `0x704` |
  | `UseClass` forbids the class | `0x709` |
  | the use would change nothing (`UseItemByTable::uib_CanUseItem` @ FUN_005981e0, `sp_CanUseItemCheck_ByTable` @ FUN_0056eae0, Z31 §2.2) | `0x713` |
  | no use skill, or the use skill in its cooldown | `0x70D` |

  Built are the potions (`GameData.ItemUseEffect.potion?/1`): HP up (0) is usable below `max_hp`, SP up (1) below
  `max_sp`, both (7) below either, none (6) never. A use takes one piece in one transaction with its game log row
  `item_used` (`Persistence.use_item/1`), then heals on the map instance (`Zone.MapInstance.heal/4`; `so_ply_ItemEffect`
  @ FUN_0059c730 for A, B, C: HP up is `so_Heal`, SP up `so_GainSP`, both each with 99,999; the heal rate of
  `so_Heal` @ FUN_00559ab0 is a stat of milestone 4, here 1,000 ‰) and sends `0x301A`, `0x3016 {0x700}`, `0x3001`,
  then `0x240E` when the HP changed and `0x240F` when the SP changed (capture-validation §19.6).

  Every other consumable passes the checks up to the class and then answers `0x704` with one `debug` line
  (`item use refused: item <id> (<InxName>) has no use effect in this version`); nothing is consumed. These wait for
  their milestones: abstate rows and removals of `ItemUseEffect`, action items, skill scrolls, mounts, pets, house
  items, chests, capsules, the `AmountHP` / `AmountMP` potions of `ItemUseFunction`, firecrackers, recall scrolls.
  An item that is not a consumable (`Type` not EXH) answers `0x704` without a line. Seven potion rows of
  `ItemUseEffect` are quest items (`Type` 3: `Q_KingChoco`, `Q_LChoco`, `Q_Fchoco`, `Q_ShutianApple`,
  `Q_EasterEgg`, `Q_PumpkinPudding`, `Q_Turkey`); as in the original they answer `0x704`, so 44 items heal.

  Cooldown: a successful use sets the use skill of the item (`ItemInfo.ItemUseSkill`, a `GameData.ActiveSkill` row
  by name, the last row wins) in `cooldowns` to now plus its `DlyTime`; a use of an item with the same use skill
  before that time answers `0x70D`. A refused use starts nothing. Time is `Clock.monotonic_time/1`, there is no
  timer. The field is emptied at every `0x1803`, so a map change and a new login forget it.

  Absent until their state exists: the mode check (`0x701`), the gamble game, the inventory and cell locks
  (`0x70A`), fear, "already casting" (`0x70E`), the PK-KQ rule, the Lua use triggers, the broadcast `0x3029`, a cast
  time, the inventory size (a slot beyond it in box 9 answers `0x703`, not `0x702`).

  A stored instance that differs from the item state (`{:error, :mismatch}`) or a database failure closes the
  connection with one `error` line and sends nothing. A map instance that is dead or does not answer the heal after
  the write closes the connection with the one `warning` line of `Zone.Handler` (`map instance lost` / `map instance
  did not answer`); the piece stays spent and its game log row `item_used` stays (flow document, "A map instance that
  fails after the write"). A player found off the map drops the use with a `debug` line.
  `0x3019` is accepted and does nothing.
  """

  @behaviour Zone.Flow

  alias Proto.Packets.ItemUseabortCmd
  alias Proto.Packets.ItemUseAck
  alias Proto.Packets.ItemUsecompleteCmd
  alias Proto.Packets.ItemUseReq

  # The answers of 0x3016 (Z04 §6.1); the comment is the client's text.
  # used
  @used 0x700
  # "You cannot use this."
  @cannot_use 0x702
  # the cell is empty or its item unknown
  @no_item 0x703
  # "The selected item is not usable."
  @not_usable 0x704
  # the level is below DemandLv
  @level 0x708
  # the class may not use the item
  @class 0x709
  # "Cannot use the item yet."
  @not_yet 0x70D
  # "... cannot be used in this area."
  @area 0x710
  # "The selected item does not have any effect when used."
  @no_effect 0x713
  # no item action for the equipment
  @no_action 0x722

  @no_item_id 0xFFFF
  @inventory 9
  @equipment 8
  # the equipment slots of ItemEquipEnum
  @last_equip_slot 29
  # HP and SP of the effect "both" (7): so_ply_ItemEffect calls so_Heal and so_GainSP with 99,999
  @all_up 99_999

  @type target :: :no_box | :no_slot | :empty | {:instance, Zone.Items.Instance.t()}
  @typedoc "The use skill `InxName` of an item => the monotonic millisecond from which a use is accepted again."
  @type cooldowns :: %{optional(binary()) => integer()}
  @type request :: {:use, Zone.Presence.t(), Zone.Items.owner(), box :: 0..255, target(), cooldowns()}
  @type verdict ::
          {:refuse, code :: 0x701..0x722, item :: 0..0xFFFF}
          | {:not_built, Zone.Items.Instance.t()}
          | {:use, Zone.Items.Instance.t(), hp :: non_neg_integer(), sp :: non_neg_integer(), skill :: binary(),
             dly_ms :: non_neg_integer()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | :not_on_map
          | {:refused, code :: 0x701..0x722, item :: 0..0xFFFF, box :: 0..255}
          | {:not_built, Zone.Items.Instance.t()}
          | {:used, Zone.Items.Instance.t(), packets :: [struct()], skill :: binary(), ready_at :: integer()}
          | {:failed, Zone.Items.Instance.t(), :mismatch | :database}

  @doc """
  The check of `0x3015` and `0x3019` in the world. `0x3015` names its target from the item state and asks
  `perform/1`; it refuses nothing itself, because the map check (`0x710`) comes before the cell codes.
  """
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{step: :in_world} = state, %ItemUseabortCmd{}), do: {state, []}

  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        %ItemUseReq{slot: slot, box: box}
      ),
      do: {state, [{:perform, {:item_use, {:use, p, items.owner, box, target(items, box, slot), state.cooldowns}}}]}

  defp target(_items, box, _slot) when box not in [@equipment, @inventory], do: :no_box
  defp target(_items, @equipment, slot) when slot > @last_equip_slot, do: :no_slot

  defp target(items, box, slot) do
    case Zone.Items.fetch(items, box, slot) do
      {:ok, instance} -> {:instance, instance}
      {:error, reason} when reason in [:empty, :unknown, :invalid] -> :empty
    end
  end

  @doc """
  The checks of an item use in the original's order against the live player, the box of the request, its target and
  the cooldowns at `now` (monotonic milliseconds): a refusal with its code and item ID, a consumable whose effect is
  not built, or the use of a potion with its HP and SP gain, its use skill and the skill's delay.
  """
  @spec check(Zone.Player.t(), 0..255, target(), cooldowns(), integer()) :: verdict()
  def check(%Zone.Player{} = player, box, target, cooldowns, now) do
    with :ok <- area(player.map),
         {:ok, instance, info} <- cell(target),
         :ok <- item_checks(player, box, instance, info) do
      potion(player, instance, info, cooldowns, now)
    end
  end

  defp area(map) do
    case GameData.lookup(GameData.FieldList, :map_id_client, map) do
      [%{can_item: 0} | _] -> {:refuse, @area, @no_item_id}
      [] -> {:refuse, @area, @no_item_id}
      [_field | _] -> :ok
    end
  end

  defp cell(:no_box), do: {:refuse, @cannot_use, @no_item_id}
  defp cell(:no_slot), do: {:refuse, @cannot_use, @no_item_id}
  defp cell(:empty), do: {:refuse, @no_item, @no_item_id}

  defp cell({:instance, instance}) do
    case GameData.item(instance.item_id) do
      {:ok, {info, _server}} -> {:ok, instance, info}
      :error -> {:refuse, @no_item, @no_item_id}
    end
  end

  defp item_checks(player, box, instance, info) do
    id = instance.item_id

    cond do
      player.character.level < info.demand_lv -> {:refuse, @level, id}
      instance.lot > info.max_lot -> {:refuse, @cannot_use, id}
      box == @equipment -> {:refuse, @no_action, id}
      info.type != :exh -> {:refuse, @not_usable, id}
      not class_allowed?(info, player.character.class) -> {:refuse, @class, id}
      true -> :ok
    end
  end

  defp class_allowed?(info, class) do
    case GameData.follow(info, :use_class) do
      {:ok, row} -> GameData.UseClassTypeInfo.allows?(row, class)
      :error -> false
    end
  end

  defp potion(player, instance, info, cooldowns, now) do
    case effect_row(info) do
      {:ok, row} ->
        effects = GameData.ItemUseEffect.effects(row)

        cond do
          not GameData.ItemUseEffect.potion?(row) -> {:not_built, instance}
          not Enum.any?(effects, &changes?(&1, player)) -> {:refuse, @no_effect, instance.item_id}
          true -> cooldown(instance, effects, info.item_use_skill, cooldowns, now)
        end

      :error ->
        {:not_built, instance}
    end
  end

  # the effect row counts only when its name names this item (InxName repeats 17 times in ItemInfo)
  defp effect_row(%GameData.ItemInfo{id: id, inx_name: name}) do
    with {:ok, row} <- GameData.fetch(GameData.ItemUseEffect, name),
         {:ok, %GameData.ItemInfo{id: ^id}} <- GameData.follow(row, :item_index) do
      {:ok, row}
    else
      _other -> :error
    end
  end

  defp changes?({:hp_up, _value}, p), do: p.character.hp < p.max_hp
  defp changes?({:sp_up, _value}, p), do: p.character.sp < p.max_sp
  defp changes?({:hp_sp_all_up, _value}, p), do: p.character.hp < p.max_hp or p.character.sp < p.max_sp
  defp changes?({:none, _value}, _p), do: false

  defp cooldown(instance, effects, skill_name, cooldowns, now) do
    case List.last(GameData.lookup(GameData.ActiveSkill, :inx_name, skill_name)) do
      nil ->
        {:refuse, @not_yet, instance.item_id}

      skill ->
        if Map.get(cooldowns, skill.inx_name, now) > now,
          do: {:refuse, @not_yet, instance.item_id},
          else: {:use, instance, gain(effects, :hp_up), gain(effects, :sp_up), skill.inx_name, max(skill.dly_time, 0)}
    end
  end

  defp gain(effects, kind) do
    effects
    |> Enum.map(fn
      {^kind, value} -> value
      {:hp_sp_all_up, _value} -> @all_up
      {_other, _value} -> 0
    end)
    |> Enum.sum()
    |> max(0)
  end

  @doc "Runs an item use in the connection process: the checks against the live player, the write, the heal."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:use, %Zone.Presence{} = p, owner, box, target, cooldowns}) do
    case Zone.Presence.current(p) do
      {:ok, player} -> try_use(p, player, owner, box, target, cooldowns)
      {:error, :not_on_map} -> :not_on_map
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  defp try_use(p, player, owner, box, target, cooldowns) do
    now = Clock.monotonic_time(:millisecond)

    case check(player, box, target, cooldowns, now) do
      {:refuse, code, item} -> {:refused, code, item, box}
      {:not_built, instance} -> {:not_built, instance}
      {:use, instance, hp, sp, skill, dly} -> write(p, player, owner, instance, {hp, sp}, skill, now + dly)
    end
  end

  defp write(p, player, owner, instance, {hp, sp}, skill, ready_at) do
    used = %{key: instance.key, slot: instance.slot, item_id: instance.item_id, lot: instance.lot, map: player.map}

    case Persistence.use_item(Map.merge(owner, used)) do
      :ok -> heal(p, instance, hp, sp, skill, ready_at)
      {:error, reason} when reason in [:mismatch, :database] -> {:failed, instance, reason}
    end
  end

  # The piece is spent (ADR 0015: database first). A map instance that is dead or silent now closes the connection
  # (Zone.Handler), and the piece stays spent: a dead instance lost the live player anyway, a silent one still has
  # the heal in its mailbox (docs/technical/flows/item-use.md, "A map instance that fails after the write").
  defp heal(p, instance, hp, sp, skill, ready_at) do
    case Zone.Presence.heal(p, hp, sp) do
      {:ok, packets} -> {:used, instance, packets, skill, ready_at}
      {:error, :not_on_map} -> {:used, instance, [], skill, ready_at}
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  @doc """
  The answer to the result of an item use (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler
  answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, :not_on_map), do: {state, [{:log, :debug, "item use dropped: not on the map"}]}

  def result(state, {:refused, code, item, box}),
    do: {state, [{:send, %ItemUseAck{error: code, item: item, box: box}}]}

  def result(state, {:not_built, instance}) do
    id = instance.item_id

    {state,
     [
       {:log, :debug, "item use refused: item #{id}#{name(id)} has no use effect in this version"},
       {:send, %ItemUseAck{error: @not_usable, item: instance.item_id, box: @inventory}}
     ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:used, instance, packets, skill, ready_at}) do
    {items, content} = Zone.Items.take_one(items, instance)
    cell = {@inventory, instance.slot}

    sends =
      [
        %ItemUsecompleteCmd{},
        %ItemUseAck{error: @used, item: instance.item_id, box: @inventory},
        Zone.Items.cell_change(cell, cell, content)
      ] ++ packets

    {%{state | items: items, cooldowns: Map.put(state.cooldowns, skill, ready_at)}, for(p <- sends, do: {:send, p})}
  end

  def result(%Zone.Handler{items: %Zone.Items{owner: owner}} = state, {:failed, instance, reason}) do
    {state,
     [
       {:close, :error,
        "item use failed: character #{owner.character_id}, item #{instance.item_id} in slot #{instance.slot}: " <>
          failure(reason)}
     ]}
  end

  defp failure(:mismatch), do: "the stored item differs from the item state"
  defp failure(:database), do: "database failure"

  defp name(item_id) do
    case GameData.fetch(GameData.ItemInfo, item_id) do
      {:ok, %{inx_name: inx_name}} -> " (#{inx_name})"
      :error -> ""
    end
  end
end
