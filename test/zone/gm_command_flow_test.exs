defmodule Zone.GmCommandFlowTest do
  # The GM command flow (Zone.GmCommand) called directly: the test process is the connection, a map instance RouN
  # of world 200, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Persistence.ItemInstance
  alias Proto.Packets.ActChatReq
  alias Proto.Packets.ActNoticeCmd
  alias Proto.Packets.BatHpchangeCmd
  alias Proto.Packets.BatSpchangeCmd
  alias Proto.Packets.MapLinksameCmd

  @moduletag capture_log: true

  # captured answer: 0x242A {288 STA_GMHIDEMODE, 4 200 000 000 ms}
  @hidden <<0x2A, 0x24>> <> Base.decode16!("2001000000ea56fa", case: :lower)

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, uid} = Persistence.create_account("gm", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")

    Persistence.Repo.active().query!("DELETE FROM game_log")

    c =
      Factory.character(uid, %{
        world_id: 200,
        name: "Gm1",
        login_map: "RouN",
        login_x: 5874,
        login_y: 6600,
        hp: 300,
        sp: 120,
        money: 1000
      })

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Gm1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    %{map: map, p: p, items: items, uid: uid, c: c}
  end

  # -- helpers

  defp state(p, level, items \\ nil),
    do: %Zone.Handler{checksums: [], step: :in_world, presence: %{p | admin_level: level}, items: items || items(p)}

  # the item state as the connection loads it at the map login
  defp items(p) do
    account_id = repo().get!(Persistence.Character, p.character_id).account_id
    {:ok, items} = Zone.Items.load(200, account_id, p.character_id)
    items
  end

  defp repo, do: Persistence.Repo.active()

  defp seed(c, box, slot, item_id, lot) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: box, slot: slot, item_id: item_id, lot: lot, attr: nil})
  end

  defp stored(c), do: Factory.item_instances({:character, c.id})

  defp log_rows,
    do:
      repo().all(
        from(g in Persistence.GameLog,
          where: g.type != "world_entered",
          order_by: g.id,
          select: map(g, [:type, :account_id, :character_id, :actor_account_id, :item_key, :item_id, :count]),
          select_merge: map(g, [:cen_delta, :cen_after, :details])
        )
      )

  defp hex(packet), do: packet |> Proto.encode() |> IO.iodata_to_binary() |> Base.encode16(case: :lower)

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

  describe "item and money commands" do
    test "the levels: &makeitem, &getmoney, &sethp, &setsp need 100, &cleariv 1", %{p: p, c: c} do
      seed(c, 9, 0, 3500, 5)
      state = state(p, 99)

      for line <- ["&makeitem BestLowHpPotion", "&getmoney 5", "&sethp 1", "&setsp 1"] do
        {%{sent: [], closed?: false}, log} = run(state, line)
        assert lines(log, ~s([info] Zone: GM command: character "Gm1": #{inspect(line)})) == 1
      end

      {%{sent: [_cleared]}, _log} = run(state(p, 1), "&cleariv")
      assert stored(c) == []
      assert Factory.cen(c.id) == 1000
    end

    test "&makeitem BestLowHpPotion -l10: 0x3001, the row and gm_item_created; without -l a full stack in the next cell",
         %{p: p, c: c, uid: uid} do
      {%{sent: [made], state: state}, _log} = run(state(p, 100), "&makeitem BestLowHpPotion -l10")
      assert hex(made) == "013000240024ac0d0a"
      assert stored(c) == [{9, 0, 3500, 10}]
      key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id, select: i.id))
      assert {:ok, %Zone.Items.Instance{key: ^key, lot: 10}} = Zone.Items.fetch(state.items, 9, 0)

      assert log_rows() == [
               %{
                 type: "gm_item_created",
                 account_id: uid,
                 character_id: c.id,
                 actor_account_id: uid,
                 item_key: key,
                 item_id: 3500,
                 count: 10,
                 cen_delta: nil,
                 cen_after: nil,
                 details: %{"box" => 9, "slot" => 0}
               }
             ]

      {%{sent: [made]}, _log} = run(state, "&makeitem BestLowHpPotion")
      assert hex(made) == "013001240124ac0d32"
      assert stored(c) == [{9, 0, 3500, 10}, {9, 1, 3500, 50}]

      # options: -L counts, the last -l wins, others are ignored; the options end at the first other argument
      {%{sent: [made]}, _log} = run(state(p, 100), "&makeitem BestLowHpPotion -u3 -l5 -L7 -n")
      assert hex(made) == "013002240224ac0d07"
      {%{sent: [made]}, _log} = run(state(p, 100), "&makeitem BestLowHpPotion x -l5")
      assert hex(made) == "013003240324ac0d32"
    end

    test "&makeitem refused: nothing sent, nothing written, one debug line", %{p: p, c: c} do
      refusals = [
        {"&makeitem", "&makeitem ignored: no item name"},
        {"&makeitem NoSuchItem -l3", ~s(&makeitem ignored: no item named "NoSuchItem")},
        {"&makeitem BestLowHpPotion -l0", "&makeitem ignored: lot 0 of BestLowHpPotion out of range 1..50"},
        {"&makeitem BestLowHpPotion -l51", "&makeitem ignored: lot 51 of BestLowHpPotion out of range 1..50"},
        {"&makeitem BestLowHpPotion -l", "&makeitem ignored: lot 0 of BestLowHpPotion out of range 1..50"}
      ]

      riding =
        GameData.ItemInfo |> GameData.all() |> Enum.find(&(&1.class == :riding and GameData.item(&1.id) != :error))

      refusals =
        refusals ++
          [
            {"&makeitem " <> riding.inx_name,
             "&makeitem ignored: #{riding.inx_name}: items of class riding are not built yet"}
          ]

      for {line, text} <- refusals do
        {%{sent: [], closed?: false}, log} = run(state(p, 100), line)
        assert lines(log, "[debug] Zone: #{text}, peer flow-test") == 1, line
        assert lines(log, "[debug]") == 1, line
      end

      for slot <- 0..47, do: seed(c, 9, slot, 3500, 1)
      {%{sent: [], closed?: false}, log} = run(state(p, 100), "&makeitem BestLowHpPotion")
      assert lines(log, "[debug] Zone: &makeitem ignored: inventory full, peer flow-test") == 1
      assert length(stored(c)) == 48
      assert log_rows() == []
    end

    test "&getmoney 100: 0x1033 only, the cen and gm_cen_added", %{p: p, c: c, uid: uid} do
      {%{sent: [cen], state: state}, _log} = run(state(p, 100), "&getmoney 100")
      assert hex(cen) == "33104c04000000000000"
      assert state.items.cen == 1100
      assert Factory.cen(c.id) == 1100

      assert [
               %{
                 type: "gm_cen_added",
                 account_id: ^uid,
                 character_id: id,
                 actor_account_id: ^uid,
                 cen_delta: 100,
                 cen_after: 1100,
                 item_key: nil
               }
             ] = log_rows()

      assert id == c.id

      {%{sent: [cen]}, _log} = run(state, "&getmoney 4294967295")
      assert cen.cen == 1100 + 4_294_967_295
    end

    test "&getmoney refused: nothing sent, nothing written, one debug line", %{p: p, c: c} do
      for line <- ["&getmoney", "&getmoney 0", "&getmoney -5", "&getmoney x", "&getmoney 4294967296"] do
        {%{sent: [], closed?: false}, log} = run(state(p, 100), line)
        assert lines(log, "[debug] Zone: &getmoney ignored: amount out of range, peer flow-test") == 1, line
      end

      assert Factory.cen(c.id) == 1000
      assert log_rows() == []
    end

    test "&getmoney: clamped to the room in the purse; a full purse refuses", %{p: p, c: c} do
      max = Zone.Items.max_cen()
      repo().update_all(from(x in Persistence.Character, where: x.id == ^c.id), set: [money: max - 5])

      {%{sent: [cen], state: state}, _log} = run(state(p, 100), "&getmoney 100")
      assert cen.cen == max
      assert Factory.cen(c.id) == max

      {%{sent: []}, log} = run(state, "&getmoney 100")
      assert lines(log, "[debug] Zone: &getmoney ignored: the purse is full, peer flow-test") == 1
    end

    test "&cleariv: one emptied cell per instance in slot order, box 8 kept, gm_item_destroyed per item",
         %{p: p, c: c, uid: uid} do
      seed(c, 9, 3, 3500, 4)
      seed(c, 9, 0, 3500, 7)
      seed(c, 9, 1, 3501, 2)
      seed(c, 8, 12, 1250, 1)

      {%{sent: sent, state: state}, _log} = run(state(p, 1), "&cleariv")
      assert Enum.map(sent, &hex/1) == ["0130" <> "00240024ffff", "0130" <> "01240124ffff", "0130" <> "03240324ffff"]
      assert Zone.Items.instances(state.items, 9) == []
      assert [%{slot: 12}] = Zone.Items.instances(state.items, 8)
      assert stored(c) == [{8, 12, 1250, 1}]

      rows = log_rows()
      assert Enum.map(rows, & &1.type) == List.duplicate("gm_item_destroyed", 3)
      assert Enum.all?(rows, &(&1.account_id == uid and &1.actor_account_id == uid and &1.character_id == c.id))

      assert rows |> Enum.map(&{&1.details["slot"], &1.item_id, &1.count}) |> Enum.sort() == [
               {0, 3500, 7},
               {1, 3501, 2},
               {3, 3500, 4}
             ]

      assert rows |> Enum.map(& &1.item_key) == Enum.sort(Enum.map(rows, & &1.item_key))

      # an empty inventory: nothing
      {%{sent: []}, log} = run(state, "&cleariv")
      assert lines(log, "[debug]") == 0
    end

    test "&cleariv leaves items the client is not shown, with one debug line", %{p: p, c: c} do
      seed(c, 9, 0, 3500, 1)

      repo().insert!(%ItemInstance{
        world_id: 200,
        account_id: c.account_id,
        character_id: c.id,
        box: 9,
        slot: 1,
        item_id: 65_535,
        lot: 1
      })

      {%{sent: [_one], state: state}, log} = run(state(p, 1), "&cleariv")
      assert lines(log, "[debug] Zone: &cleariv: 1 item instances not shown to the client stay, peer flow-test") == 1
      assert stored(c) == [{9, 1, 65_535, 1}]
      assert {:error, :unknown} = Zone.Items.fetch(state.items, 9, 1)
    end

    test "a mismatch closes the connection with one error line; item state and database unchanged", %{p: p, c: c} do
      id = c.id
      seed(c, 9, 0, 3500, 7)
      state = state(p, 100)
      # behind the connection's back
      repo().update_all(from(i in ItemInstance, where: i.character_id == ^id), set: [lot: 6])
      repo().update_all(from(x in Persistence.Character, where: x.id == ^id), set: [money: 999])
      before = stored(c)

      for {line, command} <- [{"&cleariv", "&cleariv"}, {"&getmoney 5", "&getmoney"}] do
        {%{sent: [], closed?: true, state: after_state}, log} = run(state, line)

        assert lines(
                 log,
                 "[error] Zone: connection closed: item operation failed: #{command}, character #{id}: " <>
                   "item state differs from the database, peer flow-test"
               ) == 1

        assert after_state.items == state.items
      end

      # the free cell the item state sees is taken in the database
      repo().delete_all(from(i in ItemInstance, where: i.character_id == ^id))
      empty = state(p, 100)
      seed(c, 9, 0, 3500, 7)
      {%{closed?: true, state: after_state}, log} = run(empty, "&makeitem BestLowHpPotion")

      assert log =~
               "[error] Zone: connection closed: item operation failed: &makeitem, character #{id}: item state differs"

      assert after_state.items == empty.items

      assert stored(c) == [{9, 0, 3500, 7}]
      assert Factory.cen(id) == 999
      assert before == [{9, 0, 3500, 6}]
      assert log_rows() == []
    end

    test "a database failure closes the connection with one error line; nothing changes", %{p: p, c: c} do
      seed(c, 9, 0, 3500, 7)
      state = state(p, 100)
      repo().query!("ALTER TABLE game_log RENAME TO game_log_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE game_log_off RENAME TO game_log") end)

      for {line, command} <- [
            {"&makeitem BestLowHpPotion", "&makeitem"},
            {"&getmoney 5", "&getmoney"},
            {"&cleariv", "&cleariv"}
          ] do
        {%{sent: [], closed?: true, state: after_state}, log} = run(state, line)

        assert lines(
                 log,
                 "[error] Zone: connection closed: item operation failed: #{command}, character #{c.id}: " <>
                   "database failure, peer flow-test"
               ) == 1

        assert after_state.items == state.items
      end

      assert stored(c) == [{9, 0, 3500, 7}]
      assert Factory.cen(c.id) == 1000
    end

    test "&sethp and &setsp: 0x240E / 0x240F, clamped to 1 .. the entry's maximum; no game log row", %{p: p} do
      state = state(p, 100)

      {%{sent: [hp]}, _log} = run(state, "&sethp 1")
      assert %BatHpchangeCmd{} = hp
      assert hex(hp) == "0e24" <> "010000000200"
      {%{sent: [sp]}, _log} = run(state, "&setsp 1")
      assert %BatSpchangeCmd{} = sp
      assert hex(sp) == "0f24" <> "01000000"
      assert {:ok, %Zone.Player{character: %{hp: 1, sp: 1}}} = Zone.MapInstance.player(p.map, p.handle)

      {%{sent: [%BatHpchangeCmd{hp: 300, order: 3}]}, _log} = run(state, "&sethp 99999999")
      {%{sent: [%BatSpchangeCmd{sp: 120}]}, _log} = run(state, "&setsp 99999999")
      {%{sent: [%BatHpchangeCmd{hp: 1, order: 4}]}, _log} = run(state, "&sethp")
      assert {:ok, %Zone.Player{character: %{hp: 1, sp: 120}, max_hp: 300, max_sp: 120}} = Zone.Presence.current(p)
      assert log_rows() == []
    end
  end

  test "an empty line or a line without & is chat, not a GM command (Z11-B43)", %{p: p} do
    state = state(p, 100)

    for content <- ["", "hide"] do
      assert {^state, [{:perform, {:chat, _p, :normal, _line}}]} = Zone.Handler.handle_packet(state, chat(content))
    end
  end
end
