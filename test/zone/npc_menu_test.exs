defmodule Zone.NpcMenuTest do
  # The NPC flow (Zone.NpcMenu) called directly: the test process is the connection, a map instance RouN of world 200
  # with the real block data and NPCs, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md,
  # "Testing a flow").
  use ExUnit.Case, async: false

  alias Proto.Packets.ActEndoftradeCmd
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.ActNpcmenuopenAck
  alias Proto.Packets.ActNpcmenuopenReq
  alias Proto.Packets.ActStopReq
  alias Proto.Packets.MapLinksameCmd
  alias Proto.Packets.MenuServermenuReq
  alias Proto.Packets.MenuShopopensoulstoneCmd
  alias Proto.Packets.MenuShopopentableItemCmd
  alias Proto.Packets.MenuShopopentableSkillCmd
  alias Proto.Packets.MenuShopopentableWeaponCmd

  @moduletag capture_log: true

  # RouN: Blacksmith James (5645, 8824, mob id 28, Merchant Weapon), Zach (5709, 8541, mob id 88, Merchant
  # WeaponTitle), between them and within 1000 units of both; the town portal NPC Gate_Town (5874, 6530, QuestNpc,
  # mob id 191); Raina (5231, 7416, StoreManager); Julia (7305, 8999, Merchant SoulStone); the Anvil (5645, 8924,
  # NPCMenu RandomOption, NPCMenu 0); Ruby (6307, 7147, Merchant Skill); the gate GateRou1 (6477, 10579)
  @smiths {5680, 8680}
  @town {5874, 6600}
  @raina {5231, 7450}
  @julia {7305, 9050}
  @ruby {6307, 7200}
  @cos_gate {6477, 10_500}

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, uid} = Persistence.create_account("npcmenu", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character at the point, entered and in the world; the state of its connection.
  defp in_world!(%{uid: uid}, {x, y}) do
    c = Factory.character(uid, %{world_id: 200, name: "Npc1", login_map: "RouN", login_x: x, login_y: y})

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Npc1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{}} = Zone.Presence.enter(entry, "127.0.0.1", self())
    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self()}}
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp click(state, npc), do: run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: npc.handle}) end)
  defp answer(state, ack), do: run(fn -> Zone.NpcMenu.packet(state, %ActNpcmenuopenAck{ack: ack}) end)

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  defp position(map, handle) do
    %{x: x, y: y} = Map.fetch!(:sys.get_state(map).players, handle)
    {x, y}
  end

  defp npc(map, mob_name), do: map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.mob_name == mob_name))

  # changes the row of an NPC in the map instance (both the list and the index hold it)
  defp change_row(map, mob_name, changes) do
    :sys.replace_state(map, fn state ->
      npcs = Enum.map(state.npcs, &changed(&1, mob_name, changes))
      index = Map.new(state.npc_index, fn {h, npc} -> {h, changed(npc, mob_name, changes)} end)
      %{state | npcs: npcs, npc_index: index}
    end)
  end

  defp changed(%{row: %{mob_name: mob_name}} = npc, mob_name, changes), do: %{npc | row: struct!(npc.row, changes)}
  defp changed(npc, _mob_name, _changes), do: npc

  # the shop of Zach opened by the player at the smiths
  defp zach_open!(map, state) do
    zach = npc(map, "RouWeaponTitleMctZach")
    {%{state: asked}, _log} = click(state, zach)
    {%{state: %{npc: {:open, _}} = opened}, _log} = answer(asked, 1)
    opened
  end

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  # -- tests

  test "5a: a click out of range or on an unknown handle sends nothing, no open NPC", %{map: map} = t do
    {_p, state} = in_world!(t, @town)
    james = npc(map, "RouSmithJames")

    {%{sent: [], state: %{npc: :none}}, _log} = click(state, james)
    {%{sent: [], state: %{npc: :none}}, _log} = click(state, %{handle: 0})
  end

  test "5b, 5e: Zach answers 0x201C {88}, 0x201D {1} opens 0x3C0B; James answers 0x201C {28}", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    at = position(map, p.handle)
    zach = npc(map, "RouWeaponTitleMctZach")
    james = npc(map, "RouSmithJames")

    {%{sent: [%ActNpcmenuopenReq{mob_id: 88}], state: %{npc: {:asked, _npc, ^at}} = asked}, _log} = click(state, zach)
    {%{sent: [window], state: opened}, _log} = answer(asked, 1)
    handle = zach.handle
    assert %MenuShopopentableItemCmd{npc_handle: ^handle, item_num: 21} = window
    assert {:open, %{role: {:merchant, :weapon_title}, mob_name: "RouWeaponTitleMctZach", at: ^at}} = opened.npc

    {%{sent: [%ActNpcmenuopenReq{mob_id: 28}], state: %{npc: {:asked, _, _}} = asked}, _log} = click(state, james)
    {%{sent: [%MenuShopopentableWeaponCmd{item_num: 62}]}, _log} = answer(asked, 1)
  end

  test "5b: a merchant with NPCMenu 0 opens its window at once, no 0x201C", %{map: map} = t do
    {_p, state} = in_world!(t, @smiths)
    change_row(map, "RouSmithJames", npc_menu: 0)
    james = npc(map, "RouSmithJames")

    {%{sent: [%MenuShopopentableWeaponCmd{item_num: 62}], state: %{npc: {:open, open}}}, _log} = click(state, james)
    assert open.role == {:merchant, :weapon}
  end

  test "a skill merchant opens 0x3C0A", %{map: map} = t do
    {_p, state} = in_world!(t, @ruby)
    {%{state: asked}, _log} = click(state, npc(map, "RouSkillRubi"))

    {%{sent: [%MenuShopopentableSkillCmd{}], state: %{npc: {:open, %{role: {:merchant, :skill}}}}}, _log} =
      answer(asked, 1)
  end

  test "5c: a merchant without a shop list opens nothing", %{map: map} = t do
    {_p, state} = in_world!(t, @smiths)
    change_row(map, "RouSmithJames", mob_name: "NoSuchMerchant")
    james = npc(map, "NoSuchMerchant")

    {%{sent: [%ActNpcmenuopenReq{mob_id: 28}], state: asked}, _log} = click(state, james)
    {%{sent: [], state: %{npc: :none}}, log} = answer(asked, 1)
    assert log =~ "[debug] Zone: merchant NoSuchMerchant on map RouN has no shop list, peer flow-test"
  end

  test "5f: a click while a shop is open is ignored, on the same NPC and on another", %{map: map} = t do
    {_p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)

    for mob_name <- ["RouWeaponTitleMctZach", "RouSmithJames"] do
      {%{sent: [], state: ^opened}, log} = click(opened, npc(map, mob_name))
      assert log =~ "[debug] Zone: NPC click dropped: NPC RouWeaponTitleMctZach is open, peer flow-test"
    end

    {%{sent: [], state: ^opened}, _log} = click(opened, %{handle: 0})
  end

  test "5g: 0x200B clears the open NPC", %{map: map} = t do
    {_p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)
    assert {%{opened | npc: :none}, []} == Zone.NpcMenu.packet(opened, %ActEndoftradeCmd{})
  end

  test "5g: a stop outside 1000 units clears the open NPC", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)
    {x, y} = @town
    move(map, p.handle, x, y)

    {%{state: %{npc: :none}}, log} = run(fn -> Zone.Handler.handle_packet(opened, %ActStopReq{x: x, y: y}) end)
    assert log =~ "[debug] Zone: open NPC closed: out of range, peer flow-test"

    # in range the open NPC stays; without one the handler adds no check
    {sx, sy} = @smiths
    move(map, p.handle, sx, sy)
    reopened = zach_open!(map, state)

    {%{state: %{npc: {:open, _}}}, _log} =
      run(fn -> Zone.Handler.handle_packet(reopened, %ActStopReq{x: sx, y: sy}) end)

    assert Zone.NpcMenu.watch(state) == []
  end

  test "5g: the next click after the player walked away replaces the open NPC", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)
    {x, y} = @town
    move(map, p.handle, x, y)

    {%{sent: [%ActNpcmenuopenReq{mob_id: 191}], state: %{npc: {:asked, _, _}}}, _log} =
      click(opened, npc(map, "Gate_Town"))

    # an unknown handle from there clears it as well
    {%{sent: [], state: %{npc: :none}}, _log} = click(opened, %{handle: 0})
  end

  test "5g: a map change clears the open NPC", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)

    {%{state: changed}, _log} = run(fn -> {opened, [Zone.Link.linkto([], p, self())]} end)
    assert {changed.step, changed.npc} == {:loading, :none}

    from = %{character_id: p.character_id, map: "RouN"}
    dest = %{map: "RouN", map_client: "RouN", x: 5680, y: 8680}
    cmd = %MapLinksameCmd{map_index: 0, x: 5680, y: 8680}

    assert {%{npc: :none, step: :loading}, _effects} =
             Zone.Link.result(opened, {:linked, :gm, from, dest, {:same, cmd}})
  end

  test "5h: 0x201D other than 1, without a menu, or from too far opens nothing", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    zach = npc(map, "RouWeaponTitleMctZach")
    {%{state: asked}, _log} = click(state, zach)

    for ack <- [0, 2] do
      {%{sent: [], state: ^asked}, _log} = answer(asked, ack)
    end

    {%{sent: [], state: ^state}, log} = answer(state, 1)
    assert log =~ "[debug] Zone: NPC menu answer dropped: no NPC menu is open, peer flow-test"

    {x, y} = @town
    move(map, p.handle, x, y)
    {%{sent: [], state: %{npc: :none}}, log} = answer(asked, 1)
    assert log =~ "[debug] Zone: NPC menu answer dropped: too far from where the menu opened, peer flow-test"
  end

  test "roles that are not built answer nothing to 0x201D; QuestNpc without a line", %{map: map} = t do
    {p, state} = in_world!(t, @raina)
    # the storage keeper is built (Zone.Storage); a row of a role that is not built takes its place
    change_row(map, "RouStoreRaina", role: "ClientMenu")

    for {mob_name, {x, y}, line} <- [
          {"RouStoreRaina", @raina, "role ClientMenu - is not built"},
          {"Gate_Town", @town, nil}
        ] do
      move(map, p.handle, x, y)
      {%{sent: [%ActNpcmenuopenReq{}], state: asked}, _log} = click(state, npc(map, mob_name))
      {%{sent: [], state: %{npc: :none}}, log} = answer(asked, 1)
      if line, do: assert(log =~ "[debug] Zone: NPC click dropped: " <> line), else: refute(log =~ "NPC click dropped")
    end
  end

  test "Julia opens the soul stone window of the character's row and becomes the open NPC", %{map: map} = t do
    {p, state} = in_world!(t, @julia)
    at = position(map, p.handle)
    julia = npc(map, "RouSoulMctJulia")
    {:ok, row} = GameData.ClassParam.fetch(1, 1)

    {%{sent: [%ActNpcmenuopenReq{}], state: asked}, _log} = click(state, julia)
    {%{sent: [window], state: opened}, _log} = answer(asked, 1)
    assert window == Zone.SoulStone.window(row)

    assert %MenuShopopensoulstoneCmd{hp_recover: 36, hp_max: 15, hp_price: 3, sp_recover: 8, sp_max: 7, sp_price: 1} =
             window

    assert {:open, %{role: :soul_stone, mob_name: "RouSoulMctJulia", at: ^at}} = opened.npc

    # P02-B31 holds for the soul stone window: a click on another NPC while Julia is open is ignored
    {%{sent: [], state: ^opened}, log} = click(opened, npc(map, "RouSmithJames"))
    assert log =~ "[debug] Zone: NPC click dropped: NPC RouSoulMctJulia is open, peer flow-test"
  end

  test "the Anvil (NPCMenu 0, NPCMenu RandomOption) answers nothing", %{map: map} = t do
    {_p, state} = in_world!(t, @smiths)
    {%{sent: [], state: %{npc: :none}}, log} = click(state, npc(map, "Anvil"))
    assert log =~ "[debug] Zone: NPC click dropped: role NPCMenu RandomOption is not built, peer flow-test"
  end

  test "a gate click opens the gate menu through Zone.Link.click/3", %{map: map} = t do
    {_p, state} = in_world!(t, @cos_gate)
    gate = map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.role_arg == "GateRou1"))
    {%{sent: [%MenuServermenuReq{}], state: %{menu: {_dest, _at, _name}, npc: :none}}, _log} = click(state, gate)
  end

  test "5i: open_in_range/2", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)
    {:open, open} = opened.npc
    {:ok, live} = Zone.Presence.current(p)

    assert Zone.NpcMenu.open_in_range(opened.npc, live) == {:ok, open}
    assert Zone.NpcMenu.open_in_range(:none, live) == :error
    {%{state: asked}, _log} = click(state, npc(map, "RouSmithJames"))
    assert Zone.NpcMenu.open_in_range(asked.npc, live) == :error
    assert Zone.NpcMenu.open_in_range(opened.npc, %{live | x: live.x + 1001}) == :error
  end

  test "a dead map instance: every request is :map_lost, a click closes with one line", %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)
    {:open, open} = opened.npc
    dead = %{p | map: dead_pid()}
    james = npc(map, "RouSmithJames")

    for request <- [
          {:click, dead, 0, :none},
          {:click, dead, 0, {:open, open}},
          {:answer, dead, james, open.at},
          {:range, dead, {:open, open}}
        ] do
      assert Zone.NpcMenu.perform(request) == {:error, :map_lost}
    end

    {%{sent: [], closed?: true}, log} = click(%{state | presence: dead}, james)
    assert log =~ "[warning] Zone: connection closed: map instance lost, peer flow-test"
  end

  test "a map instance that does not answer: every request is :map_timeout, a click closes with one line and keeps its presence",
       %{map: map} = t do
    {p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)
    {:open, open} = opened.npc
    james = npc(map, "RouSmithJames")
    # suspended, not killed: alive, but no answer within :map_call_ms
    Application.put_env(:pinata, :map_call_ms, 50)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)

    for request <- [
          {:click, p, 0, :none},
          {:click, p, 0, {:open, open}},
          {:answer, p, james, open.at},
          {:range, p, {:open, open}}
        ] do
      assert Zone.NpcMenu.perform(request) == {:error, :map_timeout}
    end

    {%{sent: [], closed?: true, state: closed}, log} = click(opened, james)
    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    refute log =~ "map instance lost"
    assert {closed.step, closed.presence, closed.npc} == {:in_world, p, opened.npc}
    :ok = :sys.resume(map)
  end

  test "a removal that got no answer clears the open NPC", %{map: map} = t do
    {_p, state} = in_world!(t, @smiths)
    opened = zach_open!(map, state)

    assert {closed, [{:log, :error, _save_line}, {:close, :warning, "map instance did not answer"}]} =
             Zone.Handler.handle_info(opened, {:map_change, {:error, {:removal_timeout, {:error, {:save, :database}}}}})

    assert {closed.step, closed.presence, closed.menu, closed.npc} == {:left, :none, :none, :none}
  end
end
