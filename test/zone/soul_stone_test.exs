defmodule Zone.SoulStoneTest do
  # The soul stone flow (Zone.SoulStone) called directly: the test process is the connection, a map instance RouN of
  # world 200 with the real block data and NPCs, TestFlow runs the effects. No sockets
  # (docs/technical/flow-modules.md, "Testing a flow"). A queue timer whose receiver is the test process is never
  # fired here (TestClock.set/1 would wait 5 s for it): firing is tested over sockets (test/soul_stone_test.exs).
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.BatHpchangeCmd
  alias Proto.Packets.BatSpchangeCmd
  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemBuyAck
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

  @moduletag capture_log: true

  @transcripts Path.expand("../replay/transcripts", __DIR__)
  @t53 "26_12_04_53_items-bound-storage-arrange-equip-briefs.txt"
  @t21 "26_11_15_21_items-drop-split-storage-use-shop.txt"

  # RouN: Julia (7305, 8999, Merchant SoulStone); Zach (5709, 8541, Merchant WeaponTitle) from the smiths' point
  @julia {7305, 9050}
  @smiths {5680, 8680}

  # level 40 Fighter (scenario 53, capture-validation §29.5) and level 33 Cleric (scenario 21, §20.3)
  @fighter %{class: 1, level: 40}
  @cleric %{class: 6, level: 33, hp: 633, sp: 738}

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("stones", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", dir()}}, id: "RouN")
    %{uid: uid, map: map}
  end

  defp dir, do: System.fetch_env!("PINATA_TEST_DATA_DIR")

  # -- helpers

  # A character with these attributes at the point, entered and in the world; the state of its connection with the
  # item state of the entry.
  defp in_world!(%{uid: uid}, {x, y}, attrs, map_name \\ "RouN") do
    defaults = %{world_id: 200, name: "Stone1", login_map: map_name, login_x: x, login_y: y}
    c = Factory.character(uid, Map.merge(defaults, attrs))

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Stone1",
      map: map_name
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    flush()
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self(), items: items}}
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp packet(state, packet), do: run(fn -> Zone.SoulStone.packet(state, packet) end)

  defp click(state, npc),
    do: run(fn -> Zone.NpcMenu.packet(state, %Proto.Packets.ActNpcclickCmd{npc_handle: npc.handle}) end)

  defp answer(state), do: run(fn -> Zone.NpcMenu.packet(state, %Proto.Packets.ActNpcmenuopenAck{ack: 1}) end)

  defp npc(map, mob_name), do: map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.mob_name == mob_name))

  defp julia_open!(map, state) do
    {%{state: asked}, _log} = click(state, npc(map, "RouSoulMctJulia"))
    {%{state: %{npc: {:open, %{role: :soul_stone}}} = opened}, _log} = answer(asked)
    opened
  end

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  defp set_points(map, handle, hp, sp) do
    :sys.replace_state(map, fn state ->
      update_in(state.players[handle], &%{&1 | character: %{&1.character | hp: hp, sp: sp}})
    end)
  end

  defp live(map, handle), do: Map.fetch!(:sys.get_state(map).players, handle)

  defp stored(id) do
    Persistence.Repo.active().one!(
      from(c in Persistence.Character,
        where: c.id == ^id,
        select: %{money: c.money, hp_stones: c.hp_stones, sp_stones: c.sp_stones}
      )
    )
  end

  defp log_rows do
    Persistence.Repo.active().all(
      from(g in Persistence.GameLog, where: g.type != "world_entered", order_by: g.id, select: g.type)
    )
  end

  defp table_off do
    repo = Persistence.Repo.active()
    repo.query!("ALTER TABLE game_log RENAME TO game_log_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE game_log_off RENAME TO game_log") end)
  end

  defp test_clock(us) do
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(us)

    on_exit(fn ->
      Application.delete_env(:pinata, :clock_source)
      TestClock.reset()
    end)
  end

  defp flush do
    receive do
      {:cluster, _} -> flush()
    after
      0 -> :ok
    end
  end

  # the body (opcode and payload) of a transcript line, 1-based
  defp captured(file, n) do
    [_time, _conn, _dir, "0x" <> op, payload] =
      @transcripts |> Path.join(file) |> File.read!() |> String.split("\n") |> Enum.at(n - 1) |> String.split(" ")

    payload = if payload == "-", do: <<>>, else: Base.decode16!(payload, case: :lower)
    <<String.to_integer(op, 16)::little-16, payload::binary>>
  end

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  # -- the window

  test "window: the captured 0x3C05 of a level 40 Fighter; Julia becomes the open NPC", %{map: map} = t do
    {_p, state} = in_world!(t, @julia, @fighter)
    {%{state: asked}, _log} = click(state, npc(map, "RouSoulMctJulia"))
    {%{sent: [window], state: opened}, _log} = answer(asked)
    assert Proto.encode(window) == captured(@t53, 595)
    assert {:open, %{role: :soul_stone, mob_name: "RouSoulMctJulia"}} = opened.npc
  end

  test "window of a level 33 Cleric", %{map: map} = t do
    {_p, state} = in_world!(t, @julia, @cleric)
    {%{state: asked}, _log} = click(state, npc(map, "RouSoulMctJulia"))
    {%{sent: [window]}, _log} = answer(asked)
    assert Proto.encode(window) == captured(@t21, 3829)
  end

  test "window: a class without a level row sends nothing", %{map: map} = t do
    {_p, state} = in_world!(t, @julia, %{class: 0})
    {%{state: asked}, _log} = click(state, npc(map, "RouSoulMctJulia"))
    {%{sent: [], state: %{npc: :none}}, log} = answer(asked)

    assert log =~
             "[debug] Zone: soul stone merchant RouSoulMctJulia: no level row for class 0 level 1, peer flow-test"
  end

  # -- purchase

  test "four HP stones one by one (§29.5): the captured answers, the item state and the stored row agree",
       %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@fighter, %{hp_stones: 15, money: 101_000}))
    state = julia_open!(map, state)

    state =
      for {cen_line, n} <- Enum.with_index([601, 605, 613, 617], 1), reduce: state do
        state ->
          {%{sent: sent, state: state, closed?: false}, _log} = packet(state, %SoulstoneHpBuyReq{number: 1})
          assert [%CharCenchangeCmd{}, %SoulstoneHpBuyAck{}, %ItemBuyAck{code: 0x201}] = sent
          assert Enum.map(sent, &Proto.encode/1) == Enum.map(cen_line..(cen_line + 2), &captured(@t53, &1))
          assert {state.items.cen, state.items.hp_stones} == {101_000 - 80 * n, 15 + n}
          assert stored(p.character_id) == %{money: 101_000 - 80 * n, hp_stones: 15 + n, sp_stones: 0}
          state
      end

    assert {state.items.cen, state.items.hp_stones} == {100_680, 19}
    assert log_rows() == List.duplicate("soul_stones_bought", 4)
  end

  test "an SP purchase of 42 stones (§20.3)", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{sp_stones: 9, money: 2000}))
    state = julia_open!(map, state)
    {%{sent: sent, state: state}, _log} = packet(state, %SoulstoneSpBuyReq{number: 42})
    assert sent == [%CharCenchangeCmd{cen: 446}, %SoulstoneSpBuyAck{total: 51}, %ItemBuyAck{code: 0x201}]
    assert {state.items.cen, state.items.sp_stones} == {446, 51}
    assert stored(p.character_id) == %{money: 446, hp_stones: 0, sp_stones: 51}
  end

  test "purchase refusals: limit, cen, no soul stone merchant, out of range; number 0", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@fighter, %{hp_stones: 15, money: 79}))
    before = stored(p.character_id)
    opened = julia_open!(map, state)

    {%{sent: [%SoulstoneBuyfailAck{error: 0x742}], state: ^opened}, log} =
      packet(opened, %SoulstoneHpBuyReq{number: 156})

    assert log =~ "[debug] Zone: soul stone purchase refused: over the limit of 170, peer flow-test"

    {%{sent: [%SoulstoneBuyfailAck{error: 0x743}], state: ^opened}, log} = packet(opened, %SoulstoneHpBuyReq{number: 1})
    assert log =~ "[debug] Zone: soul stone purchase refused: 80 cen needed, peer flow-test"

    {%{sent: [%SoulstoneBuyfailAck{error: 0x741}]}, log} = packet(state, %SoulstoneHpBuyReq{number: 1})
    assert log =~ "[debug] Zone: soul stone purchase refused: no soul stone merchant is open, peer flow-test"

    {%{sent: [], state: ^opened}, log} = packet(opened, %SoulstoneHpBuyReq{number: 0})
    assert log =~ "[info] Zone: soul stone purchase ignored: number 0, peer flow-test"

    move(map, p.handle, 7305, 7900)

    {%{sent: [%SoulstoneBuyfailAck{error: 0x741}], state: %{npc: :none}}, log} =
      packet(opened, %SoulstoneHpBuyReq{number: 1})

    assert log =~ "[debug] Zone: open NPC closed: out of range, peer flow-test"

    assert stored(p.character_id) == before
    assert log_rows() == []
  end

  test "purchase refusals: another merchant open; a Sentinel has an SP limit of 0", %{map: map} = t do
    {p, state} = in_world!(t, @smiths, %{class: 26, level: 40, money: 10_000})
    zach = npc(map, "RouWeaponTitleMctZach")
    {%{state: asked}, _log} = click(state, zach)
    {%{state: %{npc: {:open, %{role: {:merchant, _}}}} = zach_open}, _log} = answer(asked)

    {%{sent: [%SoulstoneBuyfailAck{error: 0x741}]}, log} = packet(zach_open, %SoulstoneHpBuyReq{number: 1})
    assert log =~ "soul stone purchase refused: no soul stone merchant is open"

    move(map, p.handle, 7305, 9050)
    opened = julia_open!(map, state)
    {%{sent: [%SoulstoneBuyfailAck{error: 0x742}]}, log} = packet(opened, %SoulstoneSpBuyReq{number: 1})
    assert log =~ "soul stone purchase refused: over the limit of 0"
    assert stored(p.character_id) == %{money: 10_000, hp_stones: 0, sp_stones: 0}
    assert log_rows() == []
  end

  test "a failed write answers 0x3004 {0x206} and keeps the connection; a mismatch closes", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@fighter, %{hp_stones: 15, money: 1000}))
    opened = julia_open!(map, state)
    table_off()

    {%{sent: [%ItemBuyAck{code: 0x206}], closed?: false, state: after_fail}, log} =
      packet(opened, %SoulstoneHpBuyReq{number: 1})

    assert log =~
             "[error] Zone: soul stone purchase failed: character #{p.character_id}, database failure, peer flow-test"

    assert after_fail.items == opened.items
    assert stored(p.character_id) == %{money: 1000, hp_stones: 15, sp_stones: 0}

    Persistence.Repo.active().query!("UPDATE characters SET money = 999 WHERE id = #{p.character_id}")

    {%{sent: [], closed?: true}, log} = packet(opened, %SoulstoneHpBuyReq{number: 1})

    assert log =~
             "[error] Zone: connection closed: soul stone purchase failed: character #{p.character_id}, " <>
               "the stored cen or soul stones differ, peer flow-test"
  end

  # -- use

  test "use (§20.3): HP and SP heal, the counters go down, two game log rows", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 15, sp_stones: 51}))
    set_points(map, p.handle, 1, 1)

    {%{sent: sent, state: state}, _log} = packet(state, %SoulstoneHpUseReq{})
    assert sent == [%SoulstoneHpUsesucAck{}, %BatHpchangeCmd{hp: 444, order: 2}]

    {%{sent: sent, state: state}, _log} = packet(state, %SoulstoneSpUseReq{})
    assert sent == [%SoulstoneSpUsesucAck{}, %BatSpchangeCmd{sp: 591}]
    assert Proto.encode(List.last(sent)) == captured(@t21, 3943)

    assert {state.items.hp_stones, state.items.sp_stones} == {14, 50}
    assert stored(p.character_id) == %{money: 0, hp_stones: 14, sp_stones: 50}
    assert log_rows() == ["soul_stone_used", "soul_stone_used"]
    assert %{character: %{hp: 444, sp: 591}} = live(map, p.handle)
  end

  test "a heal clamps at the max", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 1}))
    set_points(map, p.handle, 600, 738)
    {%{sent: [%SoulstoneHpUsesucAck{}, %BatHpchangeCmd{hp: 633}]}, _log} = packet(state, %SoulstoneHpUseReq{})
  end

  test "use refusals answer 0x5006: full HP, full SP, dead; 0 stones sends nothing", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 3, sp_stones: 3}))

    {%{sent: [%SoulstoneUsefailAck{}]}, log} = packet(state, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use refused: HP is full, peer flow-test"
    {%{sent: [%SoulstoneUsefailAck{}]}, log} = packet(state, %SoulstoneSpUseReq{})
    assert log =~ "[debug] Zone: soul stone use refused: SP is full, peer flow-test"

    set_points(map, p.handle, 0, 1)
    {%{sent: [%SoulstoneUsefailAck{}]}, log} = packet(state, %SoulstoneSpUseReq{})
    assert log =~ "[debug] Zone: soul stone use refused: dead, peer flow-test"

    set_points(map, p.handle, 1, 1)
    empty = %{state | items: %{state.items | hp_stones: 0}}
    {%{sent: []}, log} = packet(empty, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use dropped: no HP stone, peer flow-test"

    assert stored(p.character_id) == %{money: 0, hp_stones: 3, sp_stones: 3}
    assert log_rows() == []
  end

  test "a use without a level row answers 0x5006", %{map: map} = t do
    {p, state} = in_world!(t, @julia, %{class: 0, hp: 100, sp: 100, hp_stones: 3})
    set_points(map, p.handle, 1, 1)
    {%{sent: [%SoulstoneUsefailAck{}]}, log} = packet(state, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use refused: no level row, peer flow-test"
    assert stored(p.character_id) == %{money: 0, hp_stones: 3, sp_stones: 0}
  end

  test "a map without items refuses; check_use/3 with a map without soul stones", t do
    start_supervised!({Zone.MapInstance, {200, "EldPri", dir()}}, id: "EldPri")
    {p, state} = in_world!(t, {896, 1122}, Map.merge(@cleric, %{hp_stones: 3}), "EldPri")
    {%{sent: [%SoulstoneUsefailAck{}]}, log} = packet(state, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use refused: the map forbids items, peer flow-test"

    {:ok, live} = Zone.Presence.current(p)
    [row | _] = GameData.lookup(GameData.FieldList, :map_id_client, "RouN")
    assert Zone.SoulStone.check_use(:hp, live, struct!(row, can_stone: 0)) == {:error, :no_stones_on_map}
  end

  test "timing: cooldown, queue window, already queued; HP and SP timers are independent", %{map: map} = t do
    t0 = 1_000_000_000
    test_clock(t0)
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 15, sp_stones: 51}))
    set_points(map, p.handle, 1, 1)

    {%{sent: [%SoulstoneHpUsesucAck{}, _]} = used, _log} = packet(state, %SoulstoneHpUseReq{})
    at = div(t0, 1000)
    assert used.state.stone_timers.hp == %{ready_at: at + 7000, queue_from: at + 5000, queued?: false}

    # the SP timer is independent
    {%{sent: [%SoulstoneSpUsesucAck{}, _], state: state}, _log} = packet(used.state, %SoulstoneSpUseReq{})

    set_points(map, p.handle, 1, 1)
    TestClock.set(t0 + 1_000_000)
    {%{sent: [], state: ^state}, log} = packet(state, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use dropped: in cooldown, peer flow-test"

    TestClock.set(t0 + 5_500_000)
    {%{sent: [], state: queued}, log} = packet(state, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use queued: HP, 1500 ms, peer flow-test"
    assert queued.stone_timers.hp.queued?

    {%{sent: [], state: ^queued}, log} = packet(queued, %SoulstoneHpUseReq{})
    assert log =~ "[debug] Zone: soul stone use dropped: already queued, peer flow-test"

    assert stored(p.character_id) == %{money: 0, hp_stones: 14, sp_stones: 50}
  end

  test "timing/3" do
    timer = %{ready_at: 7000, queue_from: 5000, queued?: false}

    for {timer, now, count, expected} <- [
          {:none, 0, 0, :no_stone},
          {:none, 0, 1, :now},
          {timer, 7000, 0, :no_stone},
          {timer, 7000, 1, :now},
          {timer, 9000, 1, :now},
          {timer, 4999, 1, :too_early},
          {timer, 1000, 1, :too_early},
          {timer, 5000, 1, {:queue, 2000}},
          {timer, 6999, 1, {:queue, 1}},
          {%{timer | queued?: true}, 5500, 1, :already_queued},
          {%{timer | queued?: true}, 7000, 1, :now}
        ] do
      assert Zone.SoulStone.timing(timer, now, count) == expected, inspect({timer, now, count})
    end
  end

  test "a failed use write closes the connection; the live HP stays", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 3}))
    set_points(map, p.handle, 1, 1)
    table_off()
    {%{sent: [], closed?: true}, log} = packet(state, %SoulstoneHpUseReq{})

    assert log =~
             "[error] Zone: connection closed: soul stone use failed: character #{p.character_id}, database failure"

    assert %{character: %{hp: 1}} = live(map, p.handle)
  end

  test "a use whose stored count differs closes the connection; the live HP stays", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 3}))
    set_points(map, p.handle, 1, 1)
    Persistence.Repo.active().query!("UPDATE characters SET hp_stones = 2 WHERE id = #{p.character_id}")
    {%{sent: [], closed?: true}, log} = packet(state, %SoulstoneHpUseReq{})

    assert log =~
             "[error] Zone: connection closed: soul stone use failed: character #{p.character_id}, " <>
               "the stored soul stones differ"

    assert %{character: %{hp: 1}} = live(map, p.handle)
    assert log_rows() == []
  end

  # The gap of issue 237: the write is committed, then the map instance fails at the heal (TestMapFailure).
  test "the map instance does not answer the heal after the write: the stone stays spent, one warning line",
       %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 3}))
    set_points(map, p.handle, 1, 1)
    Application.put_env(:pinata, :map_call_ms, 300)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)
    silent = %{p | map: TestMapFailure.start(map, :silent)}

    {%{sent: [], closed?: true}, log} = packet(%{state | presence: silent}, %SoulstoneHpUseReq{})
    :ok = :sys.resume(map)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    assert [_] = Regex.scan(~r/peer flow-test/, log)
    assert %{hp_stones: 2} = stored(p.character_id)
    assert log_rows() == ["soul_stone_used"]
    # the heal stayed in the mailbox of the map instance: it happens when the map instance runs again
    assert %{character: %{hp: 444}} = live(map, p.handle)
    flush()
  end

  test "the map instance dies at the heal after the write: the stone stays spent, one warning line",
       %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 3}))
    set_points(map, p.handle, 1, 1)
    dying = %{p | map: TestMapFailure.start(map, :dies)}

    {%{sent: [], closed?: true}, log} = packet(%{state | presence: dying}, %SoulstoneHpUseReq{})

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance lost, peer flow-test/, log)
    assert [_] = Regex.scan(~r/peer flow-test/, log)
    assert %{hp_stones: 2} = stored(p.character_id)
    assert log_rows() == ["soul_stone_used"]
    assert %{character: %{hp: 1}} = live(map, p.handle)
  end

  test "pure steps: a dropped queued use, a timer outside the world", t do
    {_p, state} = in_world!(t, @julia, @cleric)
    queued = %{state | stone_timers: %{hp: %{ready_at: 7000, queue_from: 5000, queued?: true}, sp: :none}}

    {%{sent: [], state: dropped}, log} = run(fn -> Zone.SoulStone.result(queued, {:queue_dropped, :hp, :full}) end)
    assert log =~ "[debug] Zone: queued soul stone use dropped: HP is full, peer flow-test"
    refute dropped.stone_timers.hp.queued?

    assert {left, []} = Zone.SoulStone.timer(%{queued | step: :loading}, :hp)
    refute left.stone_timers.hp.queued?
    assert {^state, []} = Zone.SoulStone.timer(state, :sp)
  end

  test "a dead map instance: a purchase and a use close with map instance lost", %{map: map} = t do
    {p, state} = in_world!(t, @julia, Map.merge(@cleric, %{hp_stones: 3}))
    opened = julia_open!(map, state)
    dead = %{p | map: dead_pid()}

    for {s, request} <- [
          {%{opened | presence: dead}, %SoulstoneHpBuyReq{number: 1}},
          {%{state | presence: dead}, %SoulstoneHpUseReq{}}
        ] do
      {%{sent: [], closed?: true}, log} = packet(s, request)
      assert log =~ "[warning] Zone: connection closed: map instance lost, peer flow-test"
    end
  end
end
