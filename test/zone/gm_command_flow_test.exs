defmodule Zone.GmCommandFlowTest do
  # The GM command flow (Zone.GmCommand) called directly: the test process is the connection, a map instance RouN
  # of world 200, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  alias Proto.Packets.ActChatReq
  alias Proto.Packets.ActNoticeCmd
  alias Proto.Packets.MapLinksameCmd

  @moduletag capture_log: true

  # captured answer: 0x242A {288 STA_GMHIDEMODE, 4 200 000 000 ms}
  @hidden <<0x2A, 0x24>> <> Base.decode16!("2001000000ea56fa", case: :lower)

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, uid} = Persistence.create_account("gm", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")

    c =
      Factory.character(uid, %{world_id: 200, name: "Gm1", login_map: "RouN", login_x: 5874, login_y: 6600})

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Gm1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{}} = Zone.Presence.enter(entry, "127.0.0.1", self())
    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    %{map: map, p: p}
  end

  # -- helpers

  defp state(p, level), do: %Zone.Handler{checksums: [], step: :in_world, presence: %{p | admin_level: level}}

  defp chat(content), do: %ActChatReq{item_link_count: 0, content: content, links: ""}

  defp run(state, content) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(Zone.GmCommand.packet(state, chat(content)))}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp lines(log, text), do: log |> String.split("\n") |> Enum.count(&String.contains?(&1, text))

  # -- tests

  test "admin level 0: no answer and no line", %{p: p} do
    state = state(p, 0)

    log =
      TestLog.capture(fn ->
        assert {^state, []} = Zone.GmCommand.packet(state, chat("&hide"))
        assert {^state, []} = Zone.GmCommand.packet(state, chat("&adminlevel"))
      end)

    refute log =~ "Zone: GM command"
  end

  test "an unknown word: \"Invalid command : <word>\" and one line", %{p: p} do
    {%{sent: sent}, log} = run(state(p, 100), "&dimensio 1")
    assert sent == [%ActNoticeCmd{unused: 0, text: "Invalid command : &dimensio"}]
    assert lines(log, ~s([info] Zone: GM command: character "Gm1": "&dimensio 1", peer flow-test)) == 1
  end

  test "a Korean alias word of the original is an unknown word", %{p: p} do
    # & + the original's alias of &hide in CP949
    word = <<"&", 0xBC, 0xFB, 0xBE, 0xEE>>
    state = state(p, 100)

    {%{sent: sent}, log} = run(state, word)
    assert sent == [%ActNoticeCmd{unused: 0, text: "Invalid command : " <> word}]
    assert lines(log, ~s([info] Zone: GM command: character "Gm1": <<38, 188, 251, 190, 238>>, peer flow-test)) == 1

    # not hidden: &show answers nothing
    {%{sent: []}, _log} = run(state, "&show")
  end

  test "a known word with too low a level: nothing, the line", %{p: p} do
    {%{sent: []}, log} = run(state(p, 10), "&dimension 1")
    assert log =~ ~s([info] Zone: GM command: character "Gm1": "&dimension 1", peer flow-test)
  end

  test "&adminlevel: the level", %{p: p} do
    {%{sent: sent}, _log} = run(state(p, 100), "&adminlevel")
    assert sent == [%ActNoticeCmd{unused: 0, text: "Admin level is 100"}]
  end

  test "&hide and &show", %{p: p} do
    state = state(p, 100)

    {%{sent: sent}, _log} = run(state, "&hide")
    assert Enum.map(sent, &Proto.encode/1) == [@hidden]

    {%{sent: sent}, _log} = run(state, "&show")
    assert Enum.map(sent, &Proto.encode/1) == [<<0x28, 0x24, p.handle::little-16, 288::little-32>>]

    # not hidden: nothing
    {%{sent: []}, _log} = run(state, "&show")
  end

  test "&dimension <n> sets the dimension of the live player", %{p: p} do
    state = state(p, 100)

    {_run, _log} = run(state, "&dimension 1")
    assert {:ok, %Zone.Player{dimension: 1}} = Zone.Presence.current(p)

    {_run, _log} = run(state, "&dimension 0")
    assert {:ok, %Zone.Player{dimension: 0}} = Zone.Presence.current(p)
  end

  test "&kickout: banned, not in game, no argument", %{p: p} do
    test = self()

    _victim =
      spawn_link(fn ->
        :ok = Cluster.Sessions.enter_world(200, "Victim")
        send(test, :entered)

        receive do
          message -> send(test, {:victim, message})
        end
      end)

    assert_receive :entered, 1000
    state = state(p, 100)

    {%{sent: sent}, _log} = run(state, "&kickout Victim")
    assert sent == [%ActNoticeCmd{unused: 0, text: "Victim is banned"}]
    assert_receive {:victim, {:cluster, {:kick, 0x068B}}}, 1000

    {%{sent: sent}, _log} = run(state, "&kickout Nobody")
    assert sent == [%ActNoticeCmd{unused: 0, text: "Nobody is not in game"}]

    {%{sent: sent}, _log} = run(state, "&kickout")
    assert sent == [%ActNoticeCmd{unused: 0, text: " is not in game"}]
  end

  test "&linkto is handed to the map change flow", %{p: p} do
    session = self()
    state = %{state(p, 100) | session: session}
    gm = %{p | admin_level: 100}

    assert {^state, [{:log, :info, _line}, effect]} = Zone.GmCommand.packet(state, chat("&linkto RouN 7000 9000"))
    assert effect == Zone.Link.linkto(["RouN", "7000", "9000"], gm, session)

    {%{sent: [%MapLinksameCmd{}], state: %{step: :loading}}, _log} = run(state, "&linkto RouN 7000 9000")
  end

  test "a line longer than 100 bytes is cut for the line and the parse", %{p: p} do
    long = "&nosuchword " <> String.duplicate("a", 120)
    {%{sent: [%ActNoticeCmd{text: "Invalid command : &nosuchword"}]}, log} = run(state(p, 100), long)
    assert log =~ ~s([info] Zone: GM command: character "Gm1": #{inspect(binary_part(long, 0, 100))}, peer flow-test)
  end

  test "a dead map instance: :map_lost, the connection closes with one line", %{map: map, p: p} do
    # stopped, not killed: a killed instance is started again with an error line of Zone.Maps
    ref = Process.monitor(map)
    :ok = stop_supervised("RouN")
    assert_receive {:DOWN, ^ref, :process, ^map, _reason}

    assert Zone.GmCommand.perform({:action, p, :hide}) == {:error, :map_lost}

    {%{sent: [], closed?: true}, log} = run(state(p, 100), "&hide")
    assert log =~ "[warning] Zone: connection closed: map instance lost, peer flow-test"
  end

  test "a map instance that does not answer: :map_timeout, the connection closes with one line", %{map: map, p: p} do
    # suspended, not killed: alive, but no answer within :map_call_ms
    Application.put_env(:pinata, :map_call_ms, 50)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)

    assert Zone.GmCommand.perform({:action, p, :hide}) == {:error, :map_timeout}

    {%{sent: [], closed?: true, state: closed}, log} = run(state(p, 100), "&hide")
    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    refute log =~ "map instance lost"
    assert closed.presence.handle == p.handle
    :ok = :sys.resume(map)
  end
end
