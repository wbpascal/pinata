defmodule Zone.Arrange do
  @moduledoc """
  The auto-arrange of the inventory on the Zone connection (flow: `docs/technical/flows/auto-arrange.md`): the request
  `0x304A NC_ITEM_AUTO_ARRANGE_INVEN_REQ` (empty) and its answer `0x304B NC_ITEM_AUTO_ARRANGE_INVEN_ACK`. Sources:
  Z31 §11.5 (`so_ply_ArrangeInven` @ FUN_00563500) and §4.9 (the grade rank, `sp_ArrangeInven_nClassifyGrade` @
  FUN_00560df0), capture-validation §30.2 and §30.3 (scenario 55, transcript 53), issues 172 and 189.

  `Zone.Arrange` is a flow module (`Zone.Flow`, tag `:arrange`, rule: `docs/technical/flow-modules.md`). It owns the
  state fields `items` and `arranged_at` of `Zone.Handler`. `packet/2` hands the item state, whether a server menu
  is open and the stamp of the last request to `perform/1`; `perform/1` reads the live player, runs the checks,
  simulates the original's steps in memory and makes the one `Persistence` call (`Persistence.arrange_items/3`, one
  transaction); `result/2` replaces the item state and sends the packets.

  The sort key of an instance, smallest first, is one 64-bit number (`key/1`):

  | Bits | Part |
  |---|---|
  | 56..63 | `ItemSortOrder`: the position of its `ItemSort_Index` in `ItemSort.shn` (`GameData.item_sort_order/1`), `0xFF` without a row |
  | 48..55 | the grade rank of `ItemInfo.ItemGradeType`: normal 7, named 6, rare 5, unique 3, charge 0, set 4, legendary 2, mythic 1, else `0xFF` |
  | 32..47 | `bnot(DemandLv)`, so that a higher level comes first |
  | 16..31 | `0xFFFF` |
  | 0..15 | the item ID |

  An empty cell, an unknown or unreadable instance and an item without game data get `0xFFFFFFFFFFFFFFFF`, so they
  come last. Only the 48 usable cells of the inventory (box 9) take part; the equipment (box 8), the slots from 48
  and the account storage never move.

  The run is a selection sort that stops at its first move (`next/1`, copied from the original): for each cell `i`
  the best later cell is the last one with the smallest key; when cell `i` is a stack below `MaxLot` (the `MaxLot`
  of `Zone.ItemMove`), the last cell with a key equal to the best one wins, also when the best cell is not `i`.
  The move of that cell onto `i` is one ordinary `0x300B` of `Zone.ItemMove.operation/3` (move, merge, exchange or
  split-and-merge); `change/2` of `Zone.ItemMove` gives the state after it. At most 192 steps per request
  (`budget/0`); the next request continues. A step that `operation/3` refuses (only a dangling `BT_Inx` or an
  unreadable occupant of the target) ends the run, as in the original: the steps before it are written and sent, then
  `0x300C` with the code of the refusal and one `debug` line.

  The checks come in this order, each answers `0x304B` with its code, writes one `debug` line and keeps the
  connection open:

  | Check | Code |
  |---|---|
  | not in the world (step `:loading`) | `0x30AA` |
  | the character is dead (`hp == 0`) | `0x30AA` |
  | a server menu is open (`menu`) | `0x30AA` |
  | less than 5 s after the last request that passed this check | `0x30A9` |

  `0x30A9` is the original's code although the 2016 client has no text for it (Z31-B29, kept: issue 172). The stamp
  `arranged_at` (`Clock.monotonic_time/1`, milliseconds) is set whenever a request passes the cooldown check, also
  for a sorted inventory, a budget end and a refused step; a refusal leaves it unchanged. It is never cleared; a new
  Zone connection starts with `:none`. `0x30AB` (item locks) and `0x30AC` are never sent: the item locks, the trade,
  the buy-wait and the mover-upgrade refusals wait for their milestones. An open shop or storage does not refuse.
  There is no GM command `ac_ArrangeInven`.

  A sorted inventory gets `0x304B {0x30A8}` alone and no transaction. Otherwise one transaction writes the final slot
  and lot of every changed row (rows that change the slot are parked in an unused box first) and the game log rows
  of the steps as manual moves would write them (`item_merged`, `item_lot_moved`; the arrange itself has no row).
  After the commit follow `0x304B {0x30A8}` and, per step, `0x3001`, `0x3001`, `0x300C {0x241}`. A failed
  `Persistence` call closes the connection with one `error` line (`auto-arrange failed: character <id>, …`); nothing
  is sent then. A player found off the map drops the request with a `debug` line.
  """

  @behaviour Zone.Flow

  import Bitwise

  alias Proto.Packets.ItemAutoArrangeInvenAck
  alias Proto.Packets.ItemAutoArrangeInvenReq
  alias Proto.Packets.ItemRelocAck
  alias Zone.Items
  alias Zone.Items.Instance

  @inventory 9
  @budget 192
  @wait_ms 5_000
  @empty_key 0xFFFFFFFFFFFFFFFF

  # the answers of 0x304B (Z31 §11.5)
  @arranged 0x30A8
  @wait 0x30A9
  @refused 0x30AA

  @type stop :: :sorted | :budget | {:refused, from :: 0..47, to :: 0..47, Zone.ItemMove.reason()}
  @type request :: {:arrange, Zone.Presence.t(), Items.t(), menu_open? :: boolean(), last :: :none | integer()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | :not_on_map
          | {:refused, :dead | :menu | :wait}
          | {:arranged, at :: integer(), [Zone.ItemMove.reloc()], stop()}
          | {:failed, character_id :: pos_integer(), :mismatch | :database}

  @doc "The number of steps of one request: the original's `sp_ArrangeInvenCnt`."
  @spec budget() :: 192
  def budget, do: @budget

  @doc """
  The check of a `0x304A`; the handler lets through `:loading` and `:in_world`. `:loading` is refused here; in the
  world the request goes to `perform/1`, because the dead check needs the live player.
  """
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{step: :loading, items: %Items{} = items} = state, %ItemAutoArrangeInvenReq{}) do
    {state,
     [
       {:log, :debug, "auto-arrange refused: character #{items.owner.character_id}, not in the world"},
       {:send, %ItemAutoArrangeInvenAck{error: @refused}}
     ]}
  end

  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Items{} = items} = state,
        %ItemAutoArrangeInvenReq{}
      ),
      do: {state, [{:perform, {:arrange, {:arrange, p, items, state.menu != :none, state.arranged_at}}}]}

  @doc """
  The sort key of the content of a cell (the return of `Zone.Items.fetch/3`), smallest first. An empty cell, an
  unknown or unreadable instance and an item without game data get `0xFFFFFFFFFFFFFFFF`.
  """
  @spec key({:ok, Instance.t()} | {:error, :empty | :unknown | :invalid}) :: 0..0xFFFFFFFFFFFFFFFF
  def key({:error, reason}) when reason in [:empty, :unknown, :invalid], do: @empty_key

  def key({:ok, %Instance{item_id: item_id}}) do
    case GameData.item(item_id) do
      {:ok, {info, server}} ->
        sort =
          case GameData.item_sort_order(server) do
            {:ok, order} -> order
            :error -> 0xFF
          end

        sort <<< 56 ||| rank(info.grade_type) <<< 48 ||| (bnot(info.demand_lv) &&& 0xFFFF) <<< 32 ||| 0xFFFF <<< 16 |||
          item_id

      :error ->
        @empty_key
    end
  end

  # sp_ArrangeInven_nClassifyGrade @ FUN_00560df0, by the number of GradeType
  defp rank(0), do: 7
  defp rank(1), do: 6
  defp rank(2), do: 5
  defp rank(3), do: 3
  defp rank(4), do: 0
  defp rank(5), do: 4
  defp rank(6), do: 2
  defp rank(7), do: 1
  defp rank(_other), do: 0xFF

  @doc """
  The next step of the original's selection sort: the cell that moves and the cell it moves onto, or `:sorted`. One
  pass that stops at the first move.
  """
  @spec next(Items.t()) :: :sorted | {from :: 1..47, to :: 0..46}
  def next(%Items{} = items) do
    n = Items.inventory_size()
    cells = for slot <- 0..(n - 1), do: Items.fetch(items, @inventory, slot)
    keys = cells |> Enum.map(&key/1) |> List.to_tuple()
    room = cells |> Enum.map(&room?/1) |> List.to_tuple()

    Enum.find_value(0..(n - 2), :sorted, fn i ->
      case best(keys, room, i, n) do
        ^i -> nil
        best -> {best, i}
      end
    end)
  end

  # the two `if` of the original stay independent: the second also runs right after the first set the best cell
  defp best(keys, room, i, n) do
    Enum.reduce((i + 1)..(n - 1), i, fn j, best ->
      best = if elem(keys, j) < elem(keys, best), do: j, else: best
      if elem(keys, j) == elem(keys, best) and elem(room, i), do: j, else: best
    end)
  end

  # a stack below its MaxLot takes the equal cell that follows
  defp room?({:ok, %Instance{} = instance}),
    do: Items.stackable?(instance) and instance.lot < Zone.ItemMove.max_lot(instance)

  defp room?({:error, _reason}), do: false

  @doc """
  Simulates the original's steps on the item state, at most `budget` of them: the steps in order, the final item
  state and why the run ended (`:sorted`, `:budget`, or the step that `Zone.ItemMove.operation/3` refused).
  """
  @spec run(Items.t(), non_neg_integer()) :: {[Zone.ItemMove.reloc()], Items.t(), stop()}
  def run(%Items{} = items, budget), do: run(items, budget, [])

  defp run(items, 0, steps), do: {Enum.reverse(steps), items, :budget}

  defp run(items, budget, steps) do
    case next(items) do
      :sorted ->
        {Enum.reverse(steps), items, :sorted}

      {from, to} ->
        case Zone.ItemMove.operation(items, {@inventory, from}, {@inventory, to}) do
          {:ok, op} ->
            {items, _packets} = Zone.ItemMove.change(items, op)
            run(items, budget - 1, [op | steps])

          {:error, reason} ->
            {Enum.reverse(steps), items, {:refused, from, to, reason}}
        end
    end
  end

  @doc """
  The three checks in order: dead, a server menu open, less than 5 s after the last request (`last` and `now` are
  monotonic milliseconds).
  """
  @spec check(Zone.Player.t(), boolean(), :none | integer(), integer()) :: :ok | {:refuse, :dead | :menu | :wait}
  def check(%Zone.Player{character: %{hp: 0}}, _menu_open?, _last, _now), do: {:refuse, :dead}
  def check(%Zone.Player{}, true, _last, _now), do: {:refuse, :menu}
  def check(%Zone.Player{}, false, :none, _now), do: :ok
  def check(%Zone.Player{}, false, last, now) when now - last < @wait_ms, do: {:refuse, :wait}
  def check(%Zone.Player{}, false, _last, _now), do: :ok

  @doc "Runs a request in the connection process: the live player, the checks, the run, the one write."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:arrange, %Zone.Presence{} = p, %Items{} = items, menu_open?, last}) do
    case Zone.Presence.current(p) do
      {:ok, player} -> arrange(player, items, menu_open?, last)
      {:error, :not_on_map} -> :not_on_map
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  defp arrange(player, items, menu_open?, last) do
    now = Clock.monotonic_time(:millisecond)

    case check(player, menu_open?, last, now) do
      {:refuse, reason} ->
        {:refused, reason}

      :ok ->
        {steps, final, stop} = run(items, @budget)
        write(items, final, steps, now, stop)
    end
  end

  defp write(_items, _final, [], now, stop), do: {:arranged, now, [], stop}

  defp write(items, final, steps, now, stop) do
    [_ | _] = changed = changed(items, final)

    case Persistence.arrange_items(items.owner, changed, logs(steps)) do
      :ok -> {:arranged, now, steps, stop}
      {:error, reason} -> {:failed, items.owner.character_id, reason}
    end
  end

  # every instance of the inventory that the run moved, merged away or gave another lot
  defp changed(items, final) do
    after_run = Map.new(Items.instances(final, @inventory), &{&1.key, &1})

    for b <- Items.instances(items, @inventory),
        to = target(b, Map.fetch(after_run, b.key)),
        to != :same do
      %{key: b.key, box: @inventory, slot: b.slot, lot: b.lot, to: to}
    end
  end

  defp target(_before, :error), do: :deleted
  defp target(%Instance{slot: slot, lot: lot}, {:ok, %Instance{slot: slot, lot: lot}}), do: :same
  defp target(_before, {:ok, %Instance{slot: slot, lot: lot}}), do: {slot, lot}

  defp logs(steps) do
    for step <- steps, log = log(step), do: log
  end

  defp log({:merge, s, t}), do: %{type: :item_merged, key: s.key, item_id: s.item_id, count: s.lot, into_key: t.key}

  defp log({:lot_move, s, t, n}),
    do: %{type: :item_lot_moved, key: s.key, item_id: s.item_id, count: n, into_key: t.key}

  defp log({:move, _s, _to}), do: nil
  defp log({:exchange, _s, _t}), do: nil

  @doc "The new item state and the packets of a request, or the close of a failed write."
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(%Zone.Handler{items: %Items{owner: owner}} = state, :not_on_map),
    do: {state, [{:log, :debug, "auto-arrange dropped: character #{owner.character_id} is not on the map"}]}

  def result(state, {:refused, :dead}), do: refuse(state, "dead", @refused)
  def result(state, {:refused, :menu}), do: refuse(state, "a server menu is open", @refused)
  # Z31-B29 kept: the 2016 client has no text for 0x30A9
  def result(state, {:refused, :wait}), do: refuse(state, "less than 5 s after the last request", @wait)

  def result(%Zone.Handler{items: %Items{} = items} = state, {:arranged, at, steps, stop}) do
    {items, step_packets} =
      Enum.reduce(steps, {items, []}, fn step, {items, sent} ->
        {items, changes} = Zone.ItemMove.change(items, step)
        {items, sent ++ for(c <- changes, do: {:send, c}) ++ [{:send, %ItemRelocAck{error: 0x241}}]}
      end)

    effects =
      stop_log(state, stop) ++ [{:send, %ItemAutoArrangeInvenAck{error: @arranged}}] ++ step_packets ++ stop_send(stop)

    {%{state | arranged_at: at, items: items}, effects}
  end

  def result(state, {:failed, id, :mismatch}),
    do: {state, [{:close, :error, "auto-arrange failed: character #{id}, the stored items differ from the item state"}]}

  def result(state, {:failed, id, :database}),
    do: {state, [{:close, :error, "auto-arrange failed: character #{id}, database failure"}]}

  defp refuse(%Zone.Handler{items: %Items{owner: owner}} = state, text, code) do
    {state,
     [
       {:log, :debug, "auto-arrange refused: character #{owner.character_id}, #{text}"},
       {:send, %ItemAutoArrangeInvenAck{error: code}}
     ]}
  end

  defp stop_log(_state, :sorted), do: []

  defp stop_log(%Zone.Handler{items: %Items{owner: owner}}, :budget),
    do: [{:log, :debug, "auto-arrange stopped after #{@budget} steps: character #{owner.character_id}"}]

  defp stop_log(%Zone.Handler{items: %Items{owner: owner}}, {:refused, from, to, reason}) do
    {_code, text} = Zone.ItemMove.refusal(reason)

    [
      {:log, :debug,
       "auto-arrange stopped: character #{owner.character_id}, the move from slot #{from} to slot #{to} was " <>
         "refused, #{text}"}
    ]
  end

  defp stop_send(:sorted), do: []
  defp stop_send(:budget), do: []

  defp stop_send({:refused, _from, _to, reason}) do
    {code, _text} = Zone.ItemMove.refusal(reason)
    [{:send, %ItemRelocAck{error: code}}]
  end
end
