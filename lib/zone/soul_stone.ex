defmodule Zone.SoulStone do
  @moduledoc """
  Soul stones of a Zone connection (flow: `docs/technical/flows/soul-stones.md`): the soul stone window `0x3C05` of a
  `Merchant SoulStone` NPC, the purchase `0x5001` / `0x5002` and the use `0x5007` / `0x5009` of HP and SP soul stones
  (Z04 §13, Z30 §3, Z12 §3.4, Z05 §2.4; capture-validation §9.6, §20.3, §26.5, §27.8, §29.5).

  `Zone.SoulStone` is a flow module (`Zone.Flow`, tag `:soul_stone`, rule: `docs/technical/flow-modules.md`). It owns
  the state field `stone_timers` of `Zone.Handler` (one timer per kind: `:none`, or the time from which a use is
  queued and the time the cooldown ends) and changes `items` (`Zone.Items`: `cen`, `hp_stones`, `sp_stones`) only
  after a successful write. It sets the open NPC only through `Zone.NpcMenu.opened/4` and `Zone.NpcMenu.result/2`.
  The heal, the stock limit and the price come from the class level table (`GameData.ClassParam`) of the
  character's class and level; the premium factors of the original are fixed at 1,000 ‰.

  Window: `Zone.NpcMenu` hands a click on a `Merchant SoulStone` row to `click/3`; the window shows the row of the
  live player and the NPC becomes the open NPC with role `:soul_stone`. Without a row nothing is sent
  (`debug` `soul stone merchant <mob name>: no level row for class <c> level <l>`).

  Purchase, checks in this order: a soul stone merchant is open (else `0x5005 {0x741}`), the player stands within
  1,000 units of where it opened (else the open NPC is cleared, `0x5005 {0x741}`), the level row exists
  (`0x5005 {0x741}`), the stones held plus `number` do not exceed the limit (`0x5005 {0x742}`), the cen cover
  `number` times the price (`0x5005 {0x743}`). Each refusal writes a `debug` line `soul stone purchase refused: …`.
  `number` 0 (the unmodified client never sends it) is ignored with an `info` line. Then
  `Persistence.buy_soul_stones/3` writes the cen, the counter and the game log row in one transaction; success
  answers `0x1033 {cen}`, `0x5003` / `0x5004 {total}`, `0x3004 {0x201}`. A database failure answers
  `0x3004 {0x206}` with an `error` line and the connection stays open (Z05 §2.4); stored values that differ from the
  item state close the connection with an `error` line (ADR 0015).

  Use, checks in this order: the player is on the map, the map allows soul stones (`FieldList` `CanStone`) and items
  (`CanItem`), HP is above 0, HP (SP) is below `max_hp` (`max_sp`) of `Zone.Player`, the level row exists; each
  failure answers `0x5006` with a `debug` line `soul stone use refused: …`. Then the timing: with no stone, earlier
  than 5 s after the last use of the kind, or with a use already queued, nothing is sent (`debug`
  `soul stone use dropped: …`). From 7 s after the last use the stone is spent at once; between 5 s and 7 s the use
  is queued and a timer (`Clock.send_after/3`, message `{:timer, {:soul_stone, kind}}`) fires it at 7 s
  (`StoneTick = now + 70`, `StoneReservationTick = now + 50`, ticks of 100 ms). Every time comparison uses
  `Clock.monotonic_time(:millisecond)`. The HP and SP timers are independent; they live in the connection state,
  end with the connection and survive a `0x1809` on the same connection.

  Spend: `Persistence.use_soul_stone/3` writes the counter and the game log row; then the map instance heals the
  player (`Zone.MapInstance.action/3` with `{:soul_stone, kind, heal}`): `0x5008` / `0x500A` and `0x240E {hp, order}`
  / `0x240F {sp}` to the user, `0x500B` / `0x500C {handle}` to the players in sight. A failed write closes the
  connection with an `error` line (ADR 0015). A map instance that is dead or does not answer the heal after the write
  closes the connection with the one `warning` line of `Zone.Handler`; the stone stays spent and its game log row
  `soul_stone_used` stays.

  Z30-B2 fixed: when a queued use fires, every check of the request is made again; a use whose conditions fail then
  (HP or SP full, dead, no stone) sends nothing and spends no stone (`debug` `queued soul stone use dropped: …`). The
  original spent the stone without a check.

  Assumptions of this version: the maxima are the HP and SP at the arrival on the map (`Zone.Player`); the modes of
  the original (masks 0x46 / 0x56) are not built, so `0x741` means only "no soul stone merchant open in range"; a
  class or level without a row opens no window, refuses a purchase with `0x741` and a use with `0x5006`, and the
  maxima of `0x1802` are 0; the HP change counter of `0x240E` is the rebuild's own (`Zone.Player.hp_order`).
  """

  @behaviour Zone.Flow

  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemBuyAck
  alias Proto.Packets.MenuShopopensoulstoneCmd
  alias Proto.Packets.SoulstoneBuyfailAck
  alias Proto.Packets.SoulstoneHpBuyAck
  alias Proto.Packets.SoulstoneHpBuyReq
  alias Proto.Packets.SoulstoneHpUseReq
  alias Proto.Packets.SoulstoneHpUsesucAck
  alias Proto.Packets.SoulstoneSpBuyAck
  alias Proto.Packets.SoulstoneSpBuyReq
  alias Proto.Packets.SoulstoneSpUseReq
  alias Proto.Packets.SoulstoneSpUsesucAck
  alias Proto.Packets.SoulstoneUsefailAck

  # StoneTick = now + 70, StoneReservationTick = now + 50 (ticks of 100 ms, Z30 §3)
  @cooldown_ms 7_000
  @queue_from_ms 5_000

  @no_merchant 0x741
  @over_limit 0x742
  @no_cen 0x743
  @bought 0x201
  @write_failed 0x206

  @type kind :: :hp | :sp
  @type timer :: :none | %{ready_at: integer(), queue_from: integer(), queued?: boolean()}
  @type timers :: %{hp: timer(), sp: timer()}
  @type use_refusal :: :not_on_map | :no_stones_on_map | :no_items_on_map | :dead | :full | :no_row
  @type buy_refusal ::
          :no_npc
          | :out_of_range
          | :no_row
          | {:stock, limit :: non_neg_integer()}
          | {:cen, price :: non_neg_integer()}
  @type request ::
          {:window, Zone.Presence.t(), Zone.Npc.t(), Zone.Grid.point()}
          | {:buy, kind(), pos_integer(), Zone.Presence.t(), Zone.Items.t(), :none | Zone.NpcMenu.t()}
          | {:use, kind(), Zone.Presence.t(), Zone.Items.t(), timer()}
          | {:fire, kind(), Zone.Presence.t(), Zone.Items.t(), timer()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:window, Zone.Npc.t(), Zone.Grid.point(), GameData.ClassParam.t()}
          | {:no_window, Zone.Npc.t(), :not_on_map | {:no_row, class :: integer(), level :: integer()}}
          | {:bought, kind(), number :: pos_integer(), price :: non_neg_integer()}
          | {:buy_refused, buy_refusal()}
          | {:buy_failed, :mismatch | :database}
          | {:used, kind(), at :: integer(), [struct()]}
          | {:use_refused, kind(), use_refusal()}
          | {:use_dropped, kind(), :no_stone | :too_early | :already_queued}
          | {:queued, kind(), wait_ms :: non_neg_integer()}
          | {:queue_dropped, kind(), use_refusal() | :no_stone}
          | {:use_failed, :mismatch | :database}

  @doc "The stock limits `{max_soul_hp, max_soul_sp}` of a class and level; `{0, 0}` without a row."
  @spec maxima(integer(), integer()) :: {non_neg_integer(), non_neg_integer()}
  def maxima(class, level) do
    case GameData.ClassParam.fetch(class, level) do
      {:ok, row} -> {max(row.max_soul_hp, 0), max(row.max_soul_sp, 0)}
      :error -> {0, 0}
    end
  end

  @doc "The soul stone window `0x3C05` of a level row."
  @spec window(GameData.ClassParam.t()) :: MenuShopopensoulstoneCmd.t()
  def window(%GameData.ClassParam{} = row) do
    %MenuShopopensoulstoneCmd{
      hp_recover: row.soul_hp,
      hp_max: row.max_soul_hp,
      hp_price: row.price_hp_stone,
      sp_recover: row.soul_sp,
      sp_max: row.max_soul_sp,
      sp_price: row.price_sp_stone
    }
  end

  @doc """
  The checks of a use on the live player and the `FieldList` row of its map, in the original's order: the map allows
  soul stones, the map allows items, HP above 0 (also for an SP stone), HP (SP) below `max_hp` (`max_sp`).
  """
  @spec check_use(kind(), Zone.Player.t(), GameData.FieldList.t()) :: :ok | {:error, use_refusal()}
  def check_use(kind, %Zone.Player{character: c} = player, %GameData.FieldList{} = field) do
    cond do
      field.can_stone != 1 -> {:error, :no_stones_on_map}
      field.can_item != 1 -> {:error, :no_items_on_map}
      c.hp == 0 -> {:error, :dead}
      kind == :hp and c.hp >= player.max_hp -> {:error, :full}
      kind == :sp and c.sp >= player.max_sp -> {:error, :full}
      true -> :ok
    end
  end

  @doc """
  When a use of a kind may happen, from its timer, the time now (ms, `Clock.monotonic_time/1`) and the stones held:
  `:now`, `{:queue, wait_ms}` in the queue window (5 s to 7 s after the last use), or why it is dropped.
  """
  @spec timing(timer(), integer(), non_neg_integer()) ::
          :now | {:queue, pos_integer()} | :too_early | :already_queued | :no_stone
  def timing(_timer, _now, 0), do: :no_stone
  def timing(:none, _now, _count), do: :now
  def timing(%{ready_at: ready_at}, now, _count) when now >= ready_at, do: :now
  def timing(%{queue_from: from, queued?: true}, now, _count) when now >= from, do: :already_queued
  def timing(%{queue_from: from, ready_at: ready_at}, now, _count) when now >= from, do: {:queue, ready_at - now}
  def timing(%{}, _now, _count), do: :too_early

  @doc "The hand-over of a click on a `Merchant SoulStone` NPC from `Zone.NpcMenu`: the window of the live player."
  @spec click(Zone.Handler.t(), Zone.Npc.t(), Zone.Grid.point()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def click(%Zone.Handler{presence: %Zone.Presence{} = p} = state, %Zone.Npc{} = npc, point),
    do: {state, [ask({:window, p, npc, point})]}

  def click(%Zone.Handler{} = state, %Zone.Npc{}, _point), do: {state, []}

  @doc """
  The queue timer of a kind fired (`{:timer, {:soul_stone, kind}}`). In the world with a queued use it runs the use;
  otherwise the queued use ends without effect.
  """
  @spec timer(Zone.Handler.t(), kind()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def timer(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        kind
      ) do
    case Map.fetch!(state.stone_timers, kind) do
      %{queued?: true} = timer -> {state, [ask({:fire, kind, p, items, timer})]}
      _none_or_idle -> {state, []}
    end
  end

  def timer(%Zone.Handler{} = state, kind), do: {unqueue(state, kind), []}

  @doc "The check of a soul stone purchase or use in the world (presence and item state present)."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{} = state, %SoulstoneHpBuyReq{number: number}), do: buy(state, :hp, number)
  def packet(%Zone.Handler{} = state, %SoulstoneSpBuyReq{number: number}), do: buy(state, :sp, number)
  def packet(%Zone.Handler{} = state, %SoulstoneHpUseReq{}), do: use_stone(state, :hp)
  def packet(%Zone.Handler{} = state, %SoulstoneSpUseReq{}), do: use_stone(state, :sp)

  defp buy(state, _kind, 0), do: {state, [{:log, :info, "soul stone purchase ignored: number 0"}]}

  defp buy(%Zone.Handler{presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state, kind, number),
    do: {state, [ask({:buy, kind, number, p, items, state.npc})]}

  defp use_stone(%Zone.Handler{presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state, kind),
    do: {state, [ask({:use, kind, p, items, Map.fetch!(state.stone_timers, kind)})]}

  defp ask(request), do: {:perform, {:soul_stone, request}}

  @doc "Runs a soul stone request in the connection process."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:window, %Zone.Presence{} = p, npc, point}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{character: c}} ->
        case GameData.ClassParam.fetch(c.class, c.level) do
          {:ok, row} -> {:window, npc, point, row}
          :error -> {:no_window, npc, {:no_row, c.class, c.level}}
        end

      {:error, :not_on_map} ->
        {:no_window, npc, :not_on_map}

      {:error, reason} when reason in [:map_lost, :map_timeout] ->
        {:error, reason}
    end
  end

  def perform({:buy, kind, number, %Zone.Presence{} = p, %Zone.Items{} = items, npc_state}) do
    case Zone.Presence.current(p) do
      {:ok, player} -> buy_checked(kind, number, player, items, npc_state)
      {:error, :not_on_map} -> {:buy_refused, :no_npc}
      {:error, reason} when reason in [:map_lost, :map_timeout] -> {:error, reason}
    end
  end

  def perform({:use, kind, %Zone.Presence{} = p, %Zone.Items{} = items, timer}) do
    now = Clock.monotonic_time(:millisecond)

    case checked_use(kind, p) do
      {:ok, row} ->
        case timing(timer, now, count(items, kind)) do
          :now -> spend(kind, p, items, row, now)
          {:queue, ms} -> queue(kind, ms)
          reason -> {:use_dropped, kind, reason}
        end

      {:error, reason} when reason in [:map_lost, :map_timeout] ->
        {:error, reason}

      {:error, reason} ->
        {:use_refused, kind, reason}
    end
  end

  def perform({:fire, kind, %Zone.Presence{} = p, %Zone.Items{} = items, %{ready_at: ready_at}}) do
    now = Clock.monotonic_time(:millisecond)

    # Z30-B2 fixed: every check again, a failing one spends nothing
    if now < ready_at, do: queue(kind, ready_at - now), else: fire(kind, p, items, checked_use(kind, p), now)
  end

  defp fire(kind, p, items, {:ok, row}, now) do
    if count(items, kind) > 0, do: spend(kind, p, items, row, now), else: {:queue_dropped, kind, :no_stone}
  end

  defp fire(_kind, _p, _items, {:error, reason}, _now) when reason in [:map_lost, :map_timeout], do: {:error, reason}
  defp fire(kind, _p, _items, {:error, reason}, _now), do: {:queue_dropped, kind, reason}

  defp buy_checked(kind, number, player, items, npc_state) do
    have = count(items, kind)

    with {:ok, _open} <- soul_stone_open(npc_state, player),
         {:ok, row} <- level_row(player),
         limit = limit(row, kind),
         :ok <- if(have + number > limit, do: {:buy_refused, {:stock, limit}}, else: :ok),
         price = number * unit_price(row, kind),
         :ok <- if(items.cen < price, do: {:buy_refused, {:cen, price}}, else: :ok) do
      purchase = %{number: number, price: price, cen: items.cen, stones: have}

      case Persistence.buy_soul_stones(items.owner, kind, purchase) do
        :ok -> {:bought, kind, number, price}
        {:error, reason} -> {:buy_failed, reason}
      end
    end
  end

  defp soul_stone_open({:open, %{role: :soul_stone}} = npc_state, player) do
    case Zone.NpcMenu.open_in_range(npc_state, player) do
      {:ok, open} -> {:ok, open}
      :error -> {:buy_refused, :out_of_range}
    end
  end

  defp soul_stone_open(_none_or_other, _player), do: {:buy_refused, :no_npc}

  defp level_row(%Zone.Player{character: c}) do
    case GameData.ClassParam.fetch(c.class, c.level) do
      {:ok, row} -> {:ok, row}
      :error -> {:buy_refused, :no_row}
    end
  end

  # -> {:ok, level row} | {:error, use_refusal() | unanswered}
  defp checked_use(kind, p) do
    with {:ok, player} <- Zone.Presence.current(p),
         {:ok, field} <- field(player),
         :ok <- check_use(kind, player, field) do
      case GameData.ClassParam.fetch(player.character.class, player.character.level) do
        {:ok, row} -> {:ok, row}
        :error -> {:error, :no_row}
      end
    end
  end

  defp field(%Zone.Player{map: map}) do
    case GameData.lookup(GameData.FieldList, :map_id_client, map) do
      [field | _] -> {:ok, field}
      [] -> {:error, :no_stones_on_map}
    end
  end

  defp spend(kind, p, items, row, now) do
    case Persistence.use_soul_stone(items.owner, kind, count(items, kind)) do
      :ok ->
        # The stone is spent (ADR 0015: database first). A dead or silent map instance closes the connection
        # (Zone.Handler) and the stone stays spent (docs/technical/flows/soul-stones.md, "Use").
        case Zone.Presence.action(p, {:soul_stone, kind, heal(row, kind)}) do
          {:ok, packets} -> {:used, kind, now, packets}
          {:error, reason} -> {:error, reason}
        end

      {:error, reason} ->
        {:use_failed, reason}
    end
  end

  defp queue(kind, ms) do
    :ok = Clock.send_after(self(), {:timer, {:soul_stone, kind}}, ms)
    {:queued, kind, ms}
  end

  @doc """
  The answer to the result of a soul stone request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the
  handler answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:window, npc, point, row}),
    do: {Zone.NpcMenu.opened(state, npc, :soul_stone, point), [{:send, window(row)}]}

  def result(state, {:no_window, npc, :not_on_map}),
    do: {state, [{:log, :debug, "soul stone merchant #{npc.row.mob_name}: not on the map"}]}

  def result(state, {:no_window, npc, {:no_row, class, level}}),
    do:
      {state,
       [{:log, :debug, "soul stone merchant #{npc.row.mob_name}: no level row for class #{class} level #{level}"}]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:bought, kind, number, price}) do
    total = count(items, kind) + number
    items = put_count(%{items | cen: items.cen - price}, kind, total)

    {%{state | items: items},
     [
       {:send, %CharCenchangeCmd{cen: items.cen}},
       {:send, buy_ack(kind, total)},
       {:send, %ItemBuyAck{code: @bought}}
     ]}
  end

  def result(state, {:buy_refused, :no_npc}),
    do:
      {state,
       [
         {:log, :debug, "soul stone purchase refused: no soul stone merchant is open"},
         {:send, %SoulstoneBuyfailAck{error: @no_merchant}}
       ]}

  def result(state, {:buy_refused, :out_of_range}) do
    {state, effects} = Zone.NpcMenu.result(state, :out_of_range)
    {state, effects ++ [{:send, %SoulstoneBuyfailAck{error: @no_merchant}}]}
  end

  def result(state, {:buy_refused, :no_row}),
    do:
      {state,
       [
         {:log, :debug, "soul stone purchase refused: no level row"},
         {:send, %SoulstoneBuyfailAck{error: @no_merchant}}
       ]}

  def result(state, {:buy_refused, {:stock, limit}}),
    do:
      {state,
       [
         {:log, :debug, "soul stone purchase refused: over the limit of #{limit}"},
         {:send, %SoulstoneBuyfailAck{error: @over_limit}}
       ]}

  def result(state, {:buy_refused, {:cen, price}}),
    do:
      {state,
       [
         {:log, :debug, "soul stone purchase refused: #{price} cen needed"},
         {:send, %SoulstoneBuyfailAck{error: @no_cen}}
       ]}

  def result(state, {:buy_failed, :database}),
    do:
      {state,
       [
         {:log, :error, "soul stone purchase failed: character #{id(state)}, database failure"},
         {:send, %ItemBuyAck{code: @write_failed}}
       ]}

  def result(state, {:buy_failed, :mismatch}),
    do:
      {state,
       [
         {:close, :error, "soul stone purchase failed: character #{id(state)}, the stored cen or soul stones differ"}
       ]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:used, kind, at, packets}) do
    items = put_count(items, kind, count(items, kind) - 1)
    timer = %{ready_at: at + @cooldown_ms, queue_from: at + @queue_from_ms, queued?: false}
    state = %{state | items: items, stone_timers: Map.put(state.stone_timers, kind, timer)}
    {state, [{:send, use_ack(kind)} | for(p <- packets, do: {:send, p})]}
  end

  def result(state, {:use_refused, kind, reason}),
    do: {state, [{:log, :debug, "soul stone use refused: #{text(kind, reason)}"}, {:send, %SoulstoneUsefailAck{}}]}

  def result(state, {:use_dropped, kind, reason}),
    do: {state, [{:log, :debug, "soul stone use dropped: #{text(kind, reason)}"}]}

  def result(state, {:queued, kind, ms}) do
    timers =
      case Map.fetch!(state.stone_timers, kind) do
        %{} = timer -> Map.put(state.stone_timers, kind, %{timer | queued?: true})
        :none -> state.stone_timers
      end

    {%{state | stone_timers: timers}, [{:log, :debug, "soul stone use queued: #{name(kind)}, #{ms} ms"}]}
  end

  def result(state, {:queue_dropped, kind, reason}),
    do: {unqueue(state, kind), [{:log, :debug, "queued soul stone use dropped: #{text(kind, reason)}"}]}

  def result(state, {:use_failed, :database}),
    do: {state, [{:close, :error, "soul stone use failed: character #{id(state)}, database failure"}]}

  def result(state, {:use_failed, :mismatch}),
    do: {state, [{:close, :error, "soul stone use failed: character #{id(state)}, the stored soul stones differ"}]}

  defp unqueue(%Zone.Handler{} = state, kind) do
    case Map.fetch!(state.stone_timers, kind) do
      %{} = timer -> %{state | stone_timers: Map.put(state.stone_timers, kind, %{timer | queued?: false})}
      :none -> state
    end
  end

  defp id(%Zone.Handler{items: %Zone.Items{owner: owner}}), do: owner.character_id

  defp count(%Zone.Items{hp_stones: n}, :hp), do: n
  defp count(%Zone.Items{sp_stones: n}, :sp), do: n

  defp put_count(%Zone.Items{} = items, :hp, n), do: %{items | hp_stones: n}
  defp put_count(%Zone.Items{} = items, :sp, n), do: %{items | sp_stones: n}

  defp limit(row, :hp), do: row.max_soul_hp
  defp limit(row, :sp), do: row.max_soul_sp

  defp unit_price(row, :hp), do: row.price_hp_stone
  defp unit_price(row, :sp), do: row.price_sp_stone

  defp heal(row, :hp), do: max(row.soul_hp, 0)
  defp heal(row, :sp), do: max(row.soul_sp, 0)

  defp buy_ack(:hp, total), do: %SoulstoneHpBuyAck{total: total}
  defp buy_ack(:sp, total), do: %SoulstoneSpBuyAck{total: total}

  defp use_ack(:hp), do: %SoulstoneHpUsesucAck{}
  defp use_ack(:sp), do: %SoulstoneSpUsesucAck{}

  defp name(:hp), do: "HP"
  defp name(:sp), do: "SP"

  defp text(_kind, :not_on_map), do: "not on the map"
  defp text(_kind, :no_stones_on_map), do: "the map forbids soul stones"
  defp text(_kind, :no_items_on_map), do: "the map forbids items"
  defp text(_kind, :dead), do: "dead"
  defp text(kind, :full), do: "#{name(kind)} is full"
  defp text(_kind, :no_row), do: "no level row"
  defp text(kind, :no_stone), do: "no #{name(kind)} stone"
  defp text(_kind, :too_early), do: "in cooldown"
  defp text(_kind, :already_queued), do: "already queued"
end
