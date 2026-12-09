defmodule Zone.LinkTest do
  # The map change flow (Zone.Link) called directly: the test process is the connection, a map instance RouN of
  # world 200 with the real block data and NPCs, TestFlow runs the effects. No sockets
  # (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false
  import TestDriver, only: [wait_until: 1]
  import Ecto.Query

  alias Proto.Packets.ActNoticeCmd
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.MapLinkotherCmd
  alias Proto.Packets.MapLinksameCmd
  alias Proto.Packets.MapTownportalAck
  alias Proto.Packets.MapTownportalReq
  alias Proto.Packets.MenuServermenuAck
  alias Proto.Packets.MenuServermenuReq

  @moduletag capture_log: true

  # near the town portal NPC Gate_Town of RouN (5874, 6530), the gate GateRou6 to EventF (4801, 4643) and the gate
  # GateRou1 to RouCos02 (6477, 10579)
  @town {5874, 6600}
  @event_gate {4801, 4690}
  @cos_gate {6477, 10_500}

  defmodule FakeSession do
    # A WorldManager session that takes every map change reservation under the handle 0x1234.
    use GenServer

    @impl GenServer
    def init(:ok), do: {:ok, :ok}

    @impl GenServer
    def handle_call({:cluster, {:reserve, _conn, %Cluster.Reservation{}}}, _from, state),
      do: {:reply, {:ok, 0x1234}, state}
  end

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, uid} = Persistence.create_account("link", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character at the point, entered and in the world; the state of its connection with the session.
  defp in_world!(%{uid: uid}, {x, y}, attrs \\ %{}, session \\ self()) do
    c =
      Factory.character(
        uid,
        Map.merge(%{world_id: 200, name: "Link1", login_map: "RouN", login_x: x, login_y: y}, attrs)
      )

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Link1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{}} = Zone.Presence.enter(entry, "127.0.0.1", self())
    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {c.id, p, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: session}}
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp row(cid), do: Persistence.Repo.active().get!(Persistence.Character, cid)

  # The game log rows of a character, in order.
  defp stay(cid) do
    Persistence.Repo.active().all(
      from(g in Persistence.GameLog,
        where: g.character_id == ^cid,
        order_by: g.id,
        select: {g.type, g.account_id, g.character_id, g.map, g.details}
      )
    )
  end

  defp delete_row(cid), do: Persistence.Repo.active().query!("DELETE FROM characters WHERE id = #{cid}")

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  defp on_map(map, handle), do: Map.fetch(:sys.get_state(map).players, handle)

  defp npc(map, fun), do: map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&fun.(&1.row))

  defp lines(log, text), do: log |> String.split("\n") |> Enum.count(&String.contains?(&1, text))

  # WorldManager of world 200 with RouVal01 on a Zone of this node at 127.0.0.1:1
  defp running_rouval01! do
    start_supervised!({WorldManager.World, %{number: 200, name: "T"}})
    zone = spawn(fn -> Process.sleep(:infinity) end)
    assert ["RouVal01"] = Cluster.WorldManager.join_zone(200, zone, {"127.0.0.1", 1}, ["RouVal01"])
  end

  # a GenServer call of the request kind waits in the mailbox of the process
  defp waiting?(pid, request) do
    {:messages, messages} = Process.info(pid, :messages)
    Enum.any?(messages, &match?({:"$gen_call", _from, call} when elem(call, 0) == request, &1))
  end

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  # -- tests

  test "a gate click opens the menu; handle 0 answers nothing, the town portal NPC its NPC menu", %{map: map} = t do
    {_cid, p, state} = in_world!(t, @cos_gate)
    gate = npc(map, &(&1.role_arg == "GateRou1"))

    {%{sent: [%MenuServermenuReq{} = m], state: opened}, _log} =
      run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: gate.handle}) end)

    assert m.title =~ ~r/^Do you want to move to .* field\?$/
    assert {m.npc_handle, m.x, m.y, m.limit_range} == {gate.handle, 6477, 10_500, 1000}
    mob_name = gate.row.mob_name
    assert {%{map: _, map_client: _, x: _, y: _}, {6477, 10_500}, ^mob_name} = opened.menu

    {%{sent: [], state: ^state}, _log} = run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: 0}) end)

    move(map, p.handle, 5874, 6600)
    town = npc(map, &(&1.mob_name == "Gate_Town"))

    # Gate_Town is a QuestNpc row with NPCMenu 1: the NPC menu of the client (Zone.NpcMenu), no gate menu
    {%{sent: [%Proto.Packets.ActNpcmenuopenReq{mob_id: 191}], state: asked}, _log} =
      run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: town.handle}) end)

    assert {asked.menu, elem(asked.npc, 0)} == {:none, :asked}
  end

  test "\"No\" closes the gate menu: a later \"Yes\" does nothing, the player stays", %{map: map} = t do
    {_cid, p, state} = in_world!(t, @cos_gate)
    gate = npc(map, &(&1.role_arg == "GateRou1"))
    {%{state: opened}, _log} = run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: gate.handle}) end)

    {%{sent: [], state: %{menu: :none} = closed}, _log} =
      run(fn -> Zone.Link.packet(opened, %MenuServermenuAck{reply: 1}) end)

    {%{sent: [], state: %{menu: :none, step: :in_world}}, log} =
      run(fn -> Zone.Link.packet(closed, %MenuServermenuAck{reply: 0}) end)

    refute log =~ "Zone: map change"
    assert {:ok, %{x: 6477, y: 10_500}} = on_map(map, p.handle)
  end

  test ":too_far: \"Yes\" from too far from where the menu opened, one debug line, the player stays",
       %{map: map} = t do
    {_cid, p, state} = in_world!(t, @cos_gate)
    gate = npc(map, &(&1.role_arg == "GateRou1"))
    {%{state: opened}, _log} = run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: gate.handle}) end)
    move(map, p.handle, 6477 + 1500, 10_500)

    {%{sent: [], state: after_answer}, log} = run(fn -> Zone.Link.packet(opened, %MenuServermenuAck{reply: 0}) end)

    assert log =~ "[debug] Zone: server menu answer dropped: too far from where the menu opened, peer flow-test"
    assert {after_answer.step, after_answer.menu} == {:in_world, :none}
    assert {:ok, _} = on_map(map, p.handle)
  end

  test ":not_running, gate: nothing sent, one info line, the player stays, nothing saved", %{map: map} = t do
    {cid, p, state} = in_world!(t, @event_gate)
    gate = npc(map, &(&1.role_arg == "GateRou6"))
    {%{state: opened}, _log} = run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: gate.handle}) end)

    {%{sent: [], state: %{step: :in_world}}, log} =
      run(fn -> Zone.Link.packet(opened, %MenuServermenuAck{reply: 0}) end)

    assert log =~
             "[info] Zone: gate #{gate.row.mob_name} on map RouN: destination EventF is not running, peer flow-test"

    assert {:ok, _} = on_map(map, p.handle)
    assert row(cid).logout_at == nil
  end

  test ":not_running, town portal: 0x19C2 and one info line", %{map: map} = t do
    {_cid, p, state} = in_world!(t, @town)

    {%{sent: sent, state: ^state}, log} = run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)

    assert sent == [%MapTownportalAck{error: 0x19C2}]
    assert lines(log, "[info] Zone: town portal refused: map RouVal01 is not running, peer flow-test") == 1
    assert {:ok, _} = on_map(map, p.handle)
  end

  test ":not_running, &linkto: \"Invalid map name\", no line", t do
    {_cid, p, state} = in_world!(t, @town)

    {%{sent: sent}, log} = run(fn -> {state, [Zone.Link.linkto(["RouVal01"], p, self())]} end)

    assert sent == [%ActNoticeCmd{unused: 0, text: "Invalid map name"}]
    refute log =~ "Zone: map change"
  end

  test ":no_map_info: the gate writes its line; the town portal answers 0x19C2, &linkto the notice", t do
    {_cid, p, state} = in_world!(t, @town)
    menu = {%{map: "Nowhere", map_client: "Nowhere", x: 1, y: 1}, {5874, 6600}, "GateX"}

    {%{sent: [], state: %{menu: :none}}, log} =
      run(fn -> Zone.Link.packet(%{state | menu: menu}, %MenuServermenuAck{reply: 0}) end)

    assert log =~ "[info] Zone: map change refused: no MapInfo row for Nowhere, peer flow-test"

    from = %{character_id: p.character_id, map: "RouN"}
    dest = %{map: "Nowhere", map_client: "Nowhere", x: 1, y: 1}

    assert {^state,
            [
              {:log, :info, "map change refused: no MapInfo row for Nowhere"},
              {:send, %MapTownportalAck{error: 0x19C2}}
            ]} = Zone.Link.result(state, {:linked, :town_portal, from, dest, {:error, :no_map_info}})

    assert {^state, [{:send, %ActNoticeCmd{unused: 0, text: "Invalid map name"}}]} =
             Zone.Link.result(state, {:linked, :gm, from, dest, {:error, :no_map_info}})
  end

  test "a failed save: 0x19C2 for the town portal, nothing for &linkto, one error line each", %{map: map} = t do
    {cid, p, state} = in_world!(t, @town)
    delete_row(cid)

    {%{sent: sent, state: %{step: :in_world}}, log} =
      run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 0}) end)

    line = "[error] Zone: map change refused: save failed: character #{cid}, character not found, peer flow-test"
    assert sent == [%MapTownportalAck{error: 0x19C2}]
    assert lines(log, line) == 1
    assert {:ok, _} = on_map(map, p.handle)

    {%{sent: [], state: %{step: :in_world}}, log} =
      run(fn -> {state, [Zone.Link.linkto(["RouN", "7000", "9000"], p, self())]} end)

    assert lines(log, line) == 1
    assert {:ok, _} = on_map(map, p.handle)
  end

  test "no session: the connection closes with one warning line, the player saved and off the map", t do
    running_rouval01!()
    {cid, p, state} = in_world!(t, @town, %{}, dead_pid())

    {%{sent: [], closed?: true, state: closed}, log} =
      run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)

    assert {closed.step, closed.presence} == {:left, :none}
    assert log =~ "[warning] Zone: connection closed: map change failed: no session, peer flow-test"
    assert Zone.Presence.current(p) == {:error, :not_on_map}
    assert row(cid).logout_at != nil
  end

  test "no session: the stay ends with the game log row world_lost (no_session), no world_left", %{uid: uid} = t do
    running_rouval01!()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {cid, _p, state} = in_world!(t, @town, %{}, dead_pid())

    {%{closed?: true}, _log} = run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)

    assert stay(cid) == [
             {"world_entered", uid, cid, "RouN", nil},
             {"world_lost", uid, cid, "RouN", %{"reason" => "no_session"}}
           ]
  end

  test "success to another map instance: the line, 0x19C1, then 0x180A; step :left", t do
    running_rouval01!()
    {:ok, session} = GenServer.start_link(FakeSession, :ok)
    {cid, _p, state} = in_world!(t, @town, %{}, session)

    {%{sent: sent, closed?: false, state: left}, log} =
      run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)

    assert [%MapTownportalAck{error: 0x19C1}, %MapLinkotherCmd{wm_handle: 0x1234, x: 13_658, y: 7812}] = sent
    assert log =~ "[info] Zone: map change: character #{cid}, map RouN to RouVal01, peer flow-test"
    assert {left.step, left.presence} == {:left, :none}
  end

  test "success inside the own map instance: 0x19C1, then 0x1809; step :loading, no map change line", t do
    {_cid, p, state} = in_world!(t, @town)

    {%{sent: sent, state: loading}, log} = run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 0}) end)

    assert [%MapTownportalAck{error: 0x19C1}, %MapLinksameCmd{x: 5874, y: 6530}] = sent
    assert {loading.step, loading.presence} == {:loading, p}
    refute log =~ "Zone: map change:"
  end

  test "town portal refusals before the change: 0x19C3, 0x19C4, 0x19C2; in :loading no perform", t do
    {_cid, _p, state} = in_world!(t, @town)

    for {index, code} <- [{200, 0x19C3}, {5, 0x19C4}] do
      {%{sent: sent}, _log} = run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: index}) end)
      assert sent == [%MapTownportalAck{error: code}]
    end

    loading = %{state | step: :loading}

    assert {^loading, [{:send, %MapTownportalAck{error: 0x19C2}}]} =
             Zone.Link.packet(loading, %MapTownportalReq{index: 1})
  end

  test "a town portal away from a town portal NPC: 0x19C2", t do
    {_cid, _p, state} = in_world!(t, @cos_gate)
    {%{sent: sent}, _log} = run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)
    assert sent == [%MapTownportalAck{error: 0x19C2}]
  end

  test "&linkto: a free spot, unknown maps, -, coordinates out of range", t do
    {_cid, p, state} = in_world!(t, @town)

    {%{sent: [%MapLinksameCmd{}], state: %{step: :loading}}, _log} =
      run(fn -> {state, [Zone.Link.linkto([], p, self())]} end)

    for args <- [["Nowhere"], ["-"], ["-", "x"]] do
      {%{sent: sent}, _log} = run(fn -> {state, [Zone.Link.linkto(args, p, self())]} end)
      assert sent == [%ActNoticeCmd{unused: 0, text: "Invalid map name"}]
    end

    {%{sent: []}, log} = run(fn -> {state, [Zone.Link.linkto(["RouN", "-5", "10"], p, self())]} end)
    assert log =~ "[info] Zone: &linkto ignored: coordinates out of range, peer flow-test"
  end

  test "a dead map instance: every request is :map_lost, the connection closes with one line", %{map: map} = t do
    {_cid, p, state} = in_world!(t, @town)
    menu = {%{map: "RouN", map_client: "RouN", x: 5874, y: 6600}, {5874, 6600}, "GateX"}
    # stopped, not killed: a killed instance is started again with an error line of Zone.Maps
    ref = Process.monitor(map)
    :ok = stop_supervised("RouN")
    assert_receive {:DOWN, ^ref, :process, ^map, _reason}

    for request <- [
          {:gate, p, self(), menu},
          {:town_portal, p, self(), 1},
          {:linkto, p, self(), []},
          {:linkto, p, self(), ["RouN"]}
        ] do
      assert Zone.Link.perform(request) == {:error, :map_lost}
    end

    {%{sent: [], closed?: true, state: closed}, log} =
      run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)

    assert log =~ "[warning] Zone: connection closed: map instance lost, peer flow-test"
    assert {closed.step, closed.presence} == {:left, :none}
  end

  test "a map change writes its line before 0x19C1 and before 0x180A or 0x1809" do
    state = %Zone.Handler{checksums: [], step: :in_world}
    p = %{character_id: 7, map: "RouN"}
    line = {:log, :info, "map change: character 7, map RouN to RouVal01"}
    town_portal = {:send, %Proto.Packets.MapTownportalAck{error: 0x19C1}}

    assert {_, [^line, ^town_portal, {:send, :cmd}]} =
             Zone.Link.result(state, {:linked, :town_portal, p, %{map: "RouVal01"}, {:other, :cmd}})

    assert {_, [^line, {:send, :cmd}]} =
             Zone.Link.result(
               state,
               {:linked, {:gate, "GateRou1", "RouN"}, p, %{map: "RouVal01"}, {:moved, :presence, :cmd}}
             )
  end

  test "a map change starts a new buy-back list, in the own map instance and onto another map" do
    entry = %{handle: 0, instance: :instance, keeps_key?: true}
    state = %Zone.Handler{checksums: [], step: :in_world, buy_back: %{next: 1, entries: [entry]}}
    p = %{character_id: 7, map: "RouN"}

    assert {%{buy_back: back, step: :loading}, _} =
             Zone.Link.result(state, {:linked, :gm, p, :none, {:same, :cmd}})

    assert back == Zone.BuyBack.new()

    assert {%{buy_back: back, step: :loading}, _} =
             Zone.Link.result(state, {:linked, :gm, p, %{map: "RouVal01"}, {:moved, :presence, :cmd}})

    assert back == Zone.BuyBack.new()
  end

  test "a map instance that does not answer: every request is :map_timeout, the connection closes with one line and keeps its presence",
       %{map: map} = t do
    {_cid, p, state} = in_world!(t, @town)
    menu = {%{map: "RouN", map_client: "RouN", x: 5874, y: 6600}, {5874, 6600}, "GateX"}
    # suspended, not killed: alive, but no answer within :map_call_ms
    Application.put_env(:pinata, :map_call_ms, 50)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)

    for request <- [
          {:gate, p, self(), menu},
          {:town_portal, p, self(), 1},
          {:linkto, p, self(), []},
          {:linkto, p, self(), ["RouN"]}
        ] do
      assert Zone.Link.perform(request) == {:error, :map_timeout}
    end

    {%{sent: [], closed?: true, state: closed}, log} =
      run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    refute log =~ "map instance lost"
    assert {closed.step, closed.presence} == {:in_world, p}
    :ok = :sys.resume(map)
  end

  test "a reconnect whose removal the map instance does not answer: the connection saves the leave itself",
       %{map: map} = t do
    running_rouval01!()
    {:ok, world} = Cluster.Registry.whereis_world_manager(200)
    {:ok, session} = GenServer.start_link(FakeSession, :ok)
    {cid, p, state} = in_world!(t, @town, %{}, session)
    # two play minutes
    state = %{state | presence: %{p | entered_at: p.entered_at - 125_000}}
    Application.put_env(:pinata, :map_call_ms, 50)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)

    # the World holds the change between the fetch of the live player and the removal
    :ok = :sys.suspend(world)
    on_exit(fn -> if Process.alive?(world), do: :sys.resume(world) end)
    task = Task.async(fn -> run(fn -> Zone.Link.packet(state, %MapTownportalReq{index: 1}) end) end)
    wait_until(fn -> waiting?(world, :zone_of) end)
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)
    :ok = :sys.resume(world)

    {%{sent: [], closed?: true, state: closed}, log} = Task.await(task)

    assert [_] = Regex.scan(~r/\[info\] Zone: left the world: character #{cid}, map RouN, peer flow-test/, log)
    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    refute log =~ "save at leave failed"
    r = row(cid)
    assert r.play_minutes == 2
    assert r.logout_at != nil

    assert [_] =
             Persistence.Repo.active().query!(
               "SELECT type FROM game_log WHERE character_id = #{cid} AND type = 'world_left'"
             ).rows

    assert {closed.step, closed.presence} == {:left, :none}
    assert Zone.Handler.terminate(closed) == []

    # the queued removal runs once the map instance answers again
    :ok = :sys.resume(map)
    wait_until(fn -> :sys.get_state(map).players == %{} end)
  end
end
