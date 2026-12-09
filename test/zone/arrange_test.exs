defmodule Zone.ArrangeTest do
  # The auto-arrange flow (Zone.Arrange) called directly: the test process is the connection, a map instance RouN of
  # world 200, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a flow"). The bytes of
  # scenario 55 are those of capture-validation §30.2 / §30.3 (transcript 53); the tests are hand-written until the
  # replay of scenario 53 exists.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.ItemAutoArrangeInvenReq
  alias Zone.Items
  alias Zone.Items.Instance

  @moduletag capture_log: true

  @s53 Path.expand("../replay/transcripts/26_12_04_53_items-bound-storage-arrange-equip-briefs.txt", __DIR__)

  # 3500 / 3501 / 3505: potions IS_POTION01 (MaxLot 50, levels 1 / 15 / 1); swords IS_ONEHANDSWORD 250 (level 1),
  # 251 (8), 252 (15), 400 (1), all normal, 401 (17, named); 352 an axe, 200 a shield, 0 boots
  @potion 3500
  @potion15 3501
  @potion_sp 3505

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("arrange", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character with the items (`{slot, item_id, lot}` or `{slot, item_id, lot, attr}`, box 9; `{box, slot, item_id,
  # lot}` for another box), entered and in the world; its presence and the state of its connection.
  defp in_world!(%{uid: uid}, items, attrs \\ %{}) do
    attrs = Map.merge(%{world_id: 200, name: "Arr1", hp: 633, sp: 738, level: 33, class: 1}, attrs)
    c = Factory.character(uid, attrs)

    for seed <- items do
      {box, slot, item_id, lot, attr} =
        case seed do
          {slot, item_id, lot} -> {9, slot, item_id, lot, nil}
          {slot, item_id, lot, attr} when is_binary(attr) -> {9, slot, item_id, lot, attr}
          {box, slot, item_id, lot} -> {box, slot, item_id, lot, nil}
        end

      :stored =
        Factory.item_instance(%{
          owner: {:character, c.id},
          box: box,
          slot: slot,
          item_id: item_id,
          lot: lot,
          attr: attr
        })
    end

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: attrs.name,
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {c, p, %Zone.Handler{checksums: [], step: :in_world, presence: p, items: items, session: self()}}
  end

  defp set_hp(map, %Zone.Presence{handle: h}, hp) do
    :sys.replace_state(map, fn s -> update_in(s.players[h].character, fn c -> %{c | hp: hp} end) end)
  end

  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp arrange(state), do: run(fn -> Zone.Arrange.packet(state, %ItemAutoArrangeInvenReq{}) end)

  defp hex(packet), do: packet |> Proto.encode() |> Base.encode16(case: :lower)

  defp stored(c), do: Factory.item_instances({:character, c.id})

  defp loaded(%{uid: uid}, c) do
    {:ok, items} = Items.load(200, uid, c.id)
    items
  end

  defp game_log do
    Persistence.Repo.active().all(
      from(g in Persistence.GameLog,
        where: g.type != "world_entered",
        order_by: g.id,
        select: %{
          type: g.type,
          item_key: g.item_key,
          item_id: g.item_id,
          count: g.count,
          details: g.details,
          map: g.map
        }
      )
    )
  end

  defp game_log_types, do: Enum.map(game_log(), & &1.type)

  defp key_at(items, slot) do
    {:ok, %Instance{key: key}} = Items.fetch(items, 9, slot)
    key
  end

  # the packet of a transcript line (1-based) as hex: opcode and payload
  defp line(n) do
    [_time, _conn, "S", "0x" <> opcode, payload] =
      @s53 |> File.read!() |> String.split("\n") |> Enum.at(n - 1) |> String.split(" ")

    {String.to_integer(opcode, 16), Base.decode16!(payload, case: :lower)}
  end

  defp line_hex(n) do
    {opcode, payload} = line(n)
    Base.encode16(<<opcode::little-16, payload::binary>>, case: :lower)
  end

  # the same, the stale bytes of a weapon's title normalised
  defp line_hex_normalised(n) do
    {opcode, <<location::binary-size(4), item_id::little-16, attr::binary>>} = line(n)

    Base.encode16(
      <<opcode::little-16, location::binary, item_id::little-16, Replay.Items.without_stale(item_id, attr)::binary>>,
      case: :lower
    )
  end

  defp line_attr(n) do
    {0x3001, <<_location::binary-size(4), _item_id::little-16, attr::binary>>} = line(n)
    attr
  end

  # transcript 53, file lines 732 to 747: 0x304B, then merge, exchange, exchange, move, move
  defp scenario_55_hex do
    ([732, 733, 734, 735] ++ [736, 737, 738, 739, 740, 741, 742, 743, 744, 745, 746, 747])
    |> Enum.map(fn n -> if n in [736, 737, 740], do: line_hex_normalised(n), else: line_hex(n) end)
  end

  # §30.2: cells 0 to 6 = 3500 x7, 352, 0, 200, 3500 x12, 250, 0 (the attributes of the weapons and the boots as
  # captured)
  defp scenario_55_seeds do
    [
      {0, @potion, 7},
      {1, 352, 1, line_attr(736)},
      {2, 0, 1, line_attr(739)},
      {3, 200, 1},
      {4, @potion, 12},
      {5, 250, 1, line_attr(737)},
      {6, 0, 1, line_attr(739)}
    ]
  end

  @scenario_55_stored [{9, 0, 3500, 19}, {9, 1, 250, 1}, {9, 2, 352, 1}, {9, 3, 200, 1}, {9, 4, 0, 1}, {9, 5, 0, 1}]

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  # -- tests

  test "the key: 3500 is 0x0307FFFEFFFF0DAC, an empty cell and an unreadable occupant come last; the budget" do
    instance = %Instance{key: 1, box: 9, slot: 0, item_id: @potion, lot: 1, upgrade: 0, expires_at: nil, attr: nil}
    assert Zone.Arrange.key({:ok, instance}) == 0x0307FFFEFFFF0DAC

    for reason <- [:empty, :unknown, :invalid],
        do: assert(Zone.Arrange.key({:error, reason}) == 0xFFFFFFFFFFFFFFFF)

    # an item without game data
    assert Zone.Arrange.key({:ok, %{instance | item_id: 65_535}}) == 0xFFFFFFFFFFFFFFFF
    assert Zone.Arrange.budget() == 192
  end

  test "scenario 55 (§30.2, transcript 53 file lines 732 to 747): merge, exchange, exchange, move, move",
       %{map: _} = t do
    {c, _p, state} = in_world!(t, scenario_55_seeds())
    {run, log} = arrange(state)

    assert Enum.map(run.sent, &hex/1) == scenario_55_hex()
    assert stored(c) == @scenario_55_stored
    assert loaded(t, c) == run.state.items

    assert [%{type: "item_merged", item_id: 3500, count: 12, details: %{"into_key" => into}, item_key: key, map: nil}] =
             game_log()

    assert key == key_at(state.items, 4)
    assert into == key_at(state.items, 0)

    assert is_integer(run.state.arranged_at)
    refute run.closed?
    assert log == ""
  end

  test "a sorted inventory gets 0x30A8 alone, writes nothing and sets the stamp", t do
    {c, _p, state} = in_world!(t, scenario_55_seeds())
    {%{state: sorted}, _log} = arrange(state)
    before_log = game_log()

    {run, log} = arrange(%{sorted | arranged_at: :none})
    assert Enum.map(run.sent, &hex/1) == ["4b30a830"]
    assert stored(c) == @scenario_55_stored
    assert game_log() == before_log
    assert is_integer(run.state.arranged_at)
    assert run.state.items == sorted.items
    assert log == ""
  end

  test "key parts below ItemSortOrder: grade, higher DemandLv first, item ID, empty cells last", t do
    keys = for id <- [401, 252, 251, 250, 400], do: Zone.Arrange.key({:ok, sword(id)})
    assert keys == Enum.sort(keys)
    assert length(Enum.uniq(keys)) == 5

    # named (401, level 17) before normal 252 (15), 251 (8), 250 (1), 400 (1; the higher ID last)
    {c, _p, state} = in_world!(t, [{0, 400, 1}, {1, 250, 1}, {2, 251, 1}, {3, 252, 1}, {4, 401, 1}])
    {run, _log} = arrange(state)
    refute run.closed?

    assert Enum.map(stored(c), fn {9, slot, id, 1} -> {slot, id} end) == [
             {0, 401},
             {1, 252},
             {2, 251},
             {3, 250},
             {4, 400}
           ]

    # the same ItemSortOrder and grade: the higher DemandLv first, whatever the item ID
    {c, _p, state} = in_world!(t, [{0, @potion_sp, 50}, {1, @potion, 50}, {2, @potion15, 50}], %{name: "Arr2", slot: 1})
    {_run, _log} = arrange(state)

    assert Enum.map(stored(c), fn {9, slot, id, 50} -> {slot, id} end) == [
             {0, @potion15},
             {1, @potion},
             {2, @potion_sp}
           ]

    # a gap: the item ends in slot 0, empty cells last
    {c, _p, state} = in_world!(t, [{5, 250, 1}], %{name: "Arr3", slot: 2})
    {run, _log} = arrange(state)
    assert Enum.map(run.sent, &hex/1) |> hd() == "4b30a830"
    assert stored(c) == [{9, 0, 250, 1}]
  end

  defp sword(id),
    do: %Instance{key: id, box: 9, slot: 0, item_id: id, lot: 1, upgrade: 0, expires_at: nil, attr: nil}

  test "a merge over MaxLot is a split-and-merge with the row item_lot_moved", t do
    {c, _p, state} = in_world!(t, [{0, @potion, 40}, {1, @potion, 30}])
    {run, _log} = arrange(state)

    assert Enum.map(run.sent, &hex/1) == ["4b30a830", "013000240124ac0d14", "013001240024ac0d32", "0c304102"]
    assert stored(c) == [{9, 0, 3500, 50}, {9, 1, 3500, 20}]

    assert [%{type: "item_lot_moved", count: 10, item_key: key, details: %{"into_key" => into}}] = game_log()
    assert key == key_at(state.items, 1)
    assert into == key_at(state.items, 0)
  end

  test "a stack over MaxLot is left as it is", t do
    {c, _p, state} = in_world!(t, [{0, @potion, 60}, {1, @potion, 10}])
    {run, _log} = arrange(state)
    assert Enum.map(run.sent, &hex/1) == ["4b30a830"]
    assert stored(c) == [{9, 0, 3500, 60}, {9, 1, 3500, 10}]
  end

  test "three part stacks merge into the first, the last cell first", t do
    {c, _p, state} = in_world!(t, [{0, @potion, 10}, {1, @potion, 10}, {2, @potion, 10}])
    {run, _log} = arrange(state)

    assert Enum.map(run.sent, &hex/1) ==
             [
               "4b30a830",
               "013000240224ffff",
               "013002240024ac0d14",
               "0c304102",
               "013000240124ffff",
               "013001240024ac0d1e",
               "0c304102"
             ]

    assert stored(c) == [{9, 0, 3500, 30}]

    assert [%{type: "item_merged", count: 10, item_key: k2, details: %{"into_key" => i2}}, second] = game_log()
    assert k2 == key_at(state.items, 2)
    assert i2 == key_at(state.items, 0)
    assert %{type: "item_merged", count: 10, item_key: k1} = second
    assert k1 == key_at(state.items, 1)

    {c, _p, state} = in_world!(t, [{0, @potion, 40}, {1, @potion, 30}, {2, @potion, 30}], %{name: "Arr2", slot: 1})
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {_run, _log} = arrange(state)
    assert stored(c) == [{9, 0, 3500, 50}, {9, 1, 3500, 50}]
    assert game_log_types() == ["item_lot_moved", "item_merged"]
  end

  test "the last equal cell wins also when the best cell is not i", t do
    {c, _p, state} = in_world!(t, [{0, @potion_sp, 5}, {1, @potion, 5}, {2, @potion, 7}])
    {[first, second, third], _final, :sorted} = Zone.Arrange.run(state.items, 192)
    assert {:exchange, %Instance{slot: 2}, %Instance{slot: 0}} = first
    assert {:merge, %Instance{slot: 1}, %Instance{slot: 0}} = second
    assert {:move, %Instance{slot: 2}, {9, 1}} = third

    {_run, _log} = arrange(state)
    assert stored(c) == [{9, 0, 3500, 12}, {9, 1, 3505, 5}]

    # cell i is not a stack: the first step moves cell 1
    {c, _p, state} = in_world!(t, [{0, 250, 1}, {1, @potion, 5}, {2, @potion, 7}], %{name: "Arr2", slot: 1})
    {[first | _], _final, :sorted} = Zone.Arrange.run(state.items, 192)
    assert {_kind, %Instance{slot: 1}, _target} = first
    {_run, _log} = arrange(state)
    assert stored(c) == [{9, 0, 3500, 12}, {9, 1, 250, 1}]
  end

  test "the budget end and its continuation", t do
    {_c, _p, state} = in_world!(t, scenario_55_seeds())
    items = state.items

    {all, _final, :sorted} = Zone.Arrange.run(items, 192)
    assert length(all) == 5

    {a, items2, :budget} = Zone.Arrange.run(items, 2)
    assert length(a) == 2
    {b, _final, :sorted} = Zone.Arrange.run(items2, 192)
    assert length(b) == 3
    assert a ++ b == all
    assert Zone.Arrange.run(items, 0) == {[], items, :budget}

    {run, log} = run(fn -> Zone.Arrange.result(state, {:arranged, 1234, a, :budget}) end)
    assert [first | rest] = Enum.map(run.sent, &hex/1)
    assert first == "4b30a830"
    assert length(rest) == 6
    assert log =~ "[debug] Zone: auto-arrange stopped after 192 steps: character #{state.items.owner.character_id}"
    assert run.state.arranged_at == 1234
  end

  describe "the checks" do
    test "step :loading answers 0x30AA and writes nothing", t do
      {c, _p, state} = in_world!(t, scenario_55_seeds())
      {run, log} = arrange(%{state | step: :loading})
      assert Enum.map(run.sent, &hex/1) == ["4b30aa30"]
      assert log =~ "[debug] Zone: auto-arrange refused: character #{c.id}, not in the world, peer flow-test"
      assert stored(c) == Enum.sort(Factory.item_instances({:character, c.id}))
      assert run.state == %{state | step: :loading}
      assert game_log() == []
    end

    test "dead answers 0x30AA, before a menu and before the cooldown", %{map: map} = t do
      {c, p, state} = in_world!(t, scenario_55_seeds())
      set_hp(map, p, 0)
      before = stored(c)
      now = Clock.monotonic_time(:millisecond)
      state = %{state | menu: {:item, :drop, nil, {0, 0}}, arranged_at: now}
      {run, log} = arrange(state)
      assert Enum.map(run.sent, &hex/1) == ["4b30aa30"]
      assert log =~ "[debug] Zone: auto-arrange refused: character #{c.id}, dead, peer flow-test"
      assert stored(c) == before
      assert run.state.arranged_at == now
      assert game_log() == []
    end

    test "a server menu open answers 0x30AA, also inside the cooldown", t do
      {c, _p, state} = in_world!(t, scenario_55_seeds())
      before = stored(c)
      now = Clock.monotonic_time(:millisecond)
      state = %{state | menu: {:item, :drop, nil, {0, 0}}, arranged_at: now}
      {run, log} = arrange(state)
      assert Enum.map(run.sent, &hex/1) == ["4b30aa30"]
      assert log =~ "[debug] Zone: auto-arrange refused: character #{c.id}, a server menu is open, peer flow-test"
      assert stored(c) == before
      assert run.state.arranged_at == now
    end

    test "less than 5 s after the last request answers 0x30A9; after it the request runs", t do
      {c, _p, state} = in_world!(t, scenario_55_seeds())
      before = stored(c)
      stamp = Clock.monotonic_time(:millisecond) - 4_000
      {run, log} = arrange(%{state | arranged_at: stamp})
      assert Enum.map(run.sent, &hex/1) == ["4b30a930"]

      assert log =~
               "[debug] Zone: auto-arrange refused: character #{c.id}, less than 5 s after the last request, peer flow-test"

      assert stored(c) == before
      assert run.state.arranged_at == stamp
      assert game_log() == []

      old = Clock.monotonic_time(:millisecond) - 5_000
      {run, _log} = arrange(%{state | arranged_at: old})
      assert hd(Enum.map(run.sent, &hex/1)) == "4b30a830"
      assert run.state.arranged_at > old
      assert stored(c) == @scenario_55_stored
    end

    test "check/4: the boundary and the order of the three", %{map: map} = t do
      {_c, p, _state} = in_world!(t, [])
      {:ok, player} = Zone.Presence.current(p)
      assert Zone.Arrange.check(player, false, 1_000, 5_999) == {:refuse, :wait}
      assert Zone.Arrange.check(player, false, 1_000, 6_000) == :ok
      assert Zone.Arrange.check(player, false, :none, 0) == :ok
      assert Zone.Arrange.check(player, true, 1_000, 1_001) == {:refuse, :menu}

      set_hp(map, p, 0)
      {:ok, dead} = Zone.Presence.current(p)
      assert Zone.Arrange.check(dead, true, 1_000, 1_001) == {:refuse, :dead}
    end

    test "an open NPC does not refuse", t do
      {c, _p, state} = in_world!(t, scenario_55_seeds())
      {run, _log} = arrange(%{state | npc: {:open, :some_npc}})
      assert hd(Enum.map(run.sent, &hex/1)) == "4b30a830"
      assert stored(c) == @scenario_55_stored
    end
  end

  test "a step that Zone.ItemMove refuses ends the run with 0x300C and the steps before it stay", t do
    {c, _p, state} = in_world!(t, [{0, 250, 1}, {1, @potion, 5}])
    before = stored(c)

    # a dangling BT_Inx for every item: every step is refused with 0x24A
    key = {GameData, GameData.BelongTypeInfo}
    table = :persistent_term.get(key)
    :persistent_term.put(key, %{table | rows: %{}})
    on_exit(fn -> :persistent_term.put(key, table) end)

    {run, log} = arrange(state)
    assert Enum.map(run.sent, &hex/1) == ["4b30a830", "0c304a02"]
    assert log =~ "[debug] Zone: auto-arrange stopped: character #{c.id}, the move from slot 1 to slot 0 was refused"
    assert log =~ "the item may not move"
    assert stored(c) == before
    assert game_log() == []
    assert is_integer(run.state.arranged_at)
    refute run.closed?
  end

  test "only the usable inventory is sorted: box 8 and slots from 48 never move", t do
    {c, _p, state} = in_world!(t, [{3, 250, 1}, {9, 60, @potion, 5}, {8, 12, 250, 1}, {2, @potion, 3}])
    {run, _log} = arrange(state)
    refute run.closed?
    assert stored(c) == [{8, 12, 250, 1}, {9, 0, 3500, 3}, {9, 1, 250, 1}, {9, 60, 3500, 5}]
  end

  describe "failures" do
    test "a stored row that differs closes the connection with one error line and writes nothing", t do
      {c, _p, state} = in_world!(t, scenario_55_seeds())
      Persistence.Repo.active().update_all(from(i in Persistence.ItemInstance, where: i.slot == 4), set: [lot: 13])
      before = stored(c)

      {run, log} = arrange(state)
      assert run.closed?
      assert run.sent == []

      assert log =~
               "[error] Zone: connection closed: auto-arrange failed: character #{c.id}, the stored items differ from the item state, peer flow-test"

      assert stored(c) == before
      assert game_log() == []
    end

    test "a database failure closes the connection", t do
      {c, _p, state} = in_world!(t, [])

      {run, log} = run(fn -> Zone.Arrange.result(state, {:failed, c.id, :database}) end)
      assert run.closed?
      assert run.sent == []
      assert log =~ "[error] Zone: connection closed: auto-arrange failed: character #{c.id}, database failure"
    end

    test "a lost map instance closes the connection", t do
      {_c, p, state} = in_world!(t, scenario_55_seeds())
      state = %{state | presence: %{p | map: dead_pid()}}
      assert {:error, :map_lost} = Zone.Arrange.perform({:arrange, state.presence, state.items, false, :none})

      {run, log} = arrange(state)
      assert run.closed?
      assert run.sent == []
      assert log =~ "map instance lost"
    end

    test "a player that is not on the map drops the request with a debug line", t do
      {c, _p, state} = in_world!(t, [])
      {run, log} = run(fn -> Zone.Arrange.result(state, :not_on_map) end)
      assert run.sent == []
      refute run.closed?
      assert log =~ "[debug] Zone: auto-arrange dropped: character #{c.id} is not on the map, peer flow-test"
    end
  end
end
