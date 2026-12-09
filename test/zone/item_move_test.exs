defmodule Zone.ItemMoveTest do
  # The item move flow (Zone.ItemMove) called directly: the test process is the connection, TestFlow runs the
  # effects, the item state is loaded from the database. No map instance and no sockets
  # (docs/technical/flow-modules.md, "Testing a flow"). The bytes of the successes are those of capture-validation
  # §19.3 (scenario 21) and §26.2 (scenario 46).
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.ItemRelocReq
  alias Proto.Packets.ItemSplitReq
  alias Zone.Items
  alias Zone.Items.Instance

  @moduletag capture_log: true

  @no_row 65_535

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("itemmove", "pw")
    c = Factory.character(uid, %{world_id: 200, name: "Move1"})
    %{uid: uid, c: c}
  end

  # -- helpers

  # seeds {slot, item_id, lot} in box 9, then the state of an in-world connection with the loaded item state
  defp state!(%{uid: uid, c: c}, seeds, step \\ :in_world) do
    for {slot, item_id, lot} <- seeds do
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    {:ok, items} = Items.load(200, uid, c.id)
    %Zone.Handler{checksums: [], step: step, items: items}
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp request(state, packet), do: run(fn -> Zone.ItemMove.packet(state, packet) end)

  defp hex(packet), do: packet |> Proto.encode() |> Base.encode16(case: :lower)

  defp cells(%{c: c}), do: Factory.item_instances({:character, c.id})

  defp keys(items), do: for({cell, %Instance{key: key}} <- items.cells, into: %{}, do: {cell, key})

  defp loaded(%{uid: uid, c: c}) do
    {:ok, items} = Items.load(200, uid, c.id)
    items
  end

  defp game_log_types,
    do: Persistence.Repo.active().all(from(g in Persistence.GameLog, order_by: g.id, select: g.type))

  # replaces the belong table by one without rows (a dangling BT_Inx for every item, as `data.strict_references =
  # false` allows) until the test ends
  defp without_belong_rows! do
    key = {GameData, GameData.BelongTypeInfo}
    table = :persistent_term.get(key)
    :persistent_term.put(key, %{table | rows: %{}})
    on_exit(fn -> :persistent_term.put(key, table) end)
  end

  defp reloc(from, to), do: %ItemRelocReq{from: from, to: to}
  defp split(from, to, lot), do: %ItemSplitReq{from: from, to: to, lot: lot}

  test "the data: item 3500 is a byte-lot stack with MaxLot 50, item 1250 a weapon, item 65535 unknown" do
    assert {:ok, {%{max_lot: 50, class: :bytelot}, _server}} = GameData.item(3500)
    assert {:ok, {%{class: :weapon}, _server}} = GameData.item(1250)
    assert GameData.fetch(GameData.ItemInfo, @no_row) == :error
  end

  # -- the table: {name, step, seeds, request, sent, stored after (:unchanged), log line ({:move | :split, text})}
  # A sent entry is the hex of a packet, or {:cell, cell, other} for the 0x3001 of the cell's content after the run.

  @table [
    {"split (§19.3, s21 line 874)", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x2409, 4},
     ["013000240024ac0d06", "013000240924ac0d04", "0e304104"], [{9, 0, 3500, 6}, {9, 9, 3500, 4}], nil},
    {"merge (§19.3, s21 line 880)", :in_world, [{0, 3500, 6}, {9, 3500, 4}], {:reloc, 0x2409, 0x2400},
     ["013000240924ffff", "013009240024ac0d0a", "0c304102"], [{9, 0, 3500, 10}], nil},
    {"split-and-merge (§26.2, s46 line 167)", :in_world, [{0, 3500, 40}, {1, 3500, 30}], {:reloc, 0x2401, 0x2400},
     ["013000240124ac0d14", "013001240024ac0d32", "0c304102"], [{9, 0, 3500, 50}, {9, 1, 3500, 20}], nil},
    {"exchange onto a full stack (§26.2, s46 line 176)", :in_world, [{0, 3500, 50}, {1, 3500, 20}],
     {:reloc, 0x2401, 0x2400}, ["013000240124ac0d32", "013001240024ac0d14", "0c304102"],
     [{9, 0, 3500, 20}, {9, 1, 3500, 50}], nil},
    {"move to an empty slot (shape of §29.4 step 3)", :in_world, [{0, 3500, 10}], {:reloc, 0x2400, 0x2405},
     ["013005240024ffff", "013000240524ac0d0a", "0c304102"], [{9, 5, 3500, 10}], nil},
    {"exchange of two items", :in_world, [{0, 3500, 10}, {1, 1250, 1}], {:reloc, 0x2400, 0x2401},
     [{:cell, {9, 0}, {9, 1}}, {:cell, {9, 1}, {9, 0}}, "0c304102"], [{9, 0, 1250, 1}, {9, 1, 3500, 10}], nil},
    {"same slot", :in_world, [{0, 3500, 10}], {:reloc, 0x2400, 0x2400}, ["0c304102"], :unchanged, nil},
    {"same slot, box 5", :in_world, [], {:reloc, 0x1400, 0x1400}, ["0c304102"], :unchanged, nil},
    # refusals
    {"reloc while loading", :loading, [{0, 3500, 10}], {:reloc, 0x2400, 0x2401}, ["0c304202"], :unchanged,
     {:move, "not in the world"}},
    {"reloc from box 6", :in_world, [], {:reloc, 0x1800, 0x2400}, ["0c304602"], :unchanged,
     {:move, "the account storage is not open"}},
    {"reloc to box 6 (s53: 0x246)", :in_world, [{0, 3500, 10}], {:reloc, 0x2400, 0x1803}, ["0c304602"], :unchanged,
     {:move, "the account storage is not open"}},
    {"reloc from box 8", :in_world, [], {:reloc, 0x200A, 0x2400}, ["0c304302"], :unchanged,
     {:move, "not a box of a move"}},
    {"reloc to box 5", :in_world, [{0, 3500, 10}], {:reloc, 0x2400, 0x1400}, ["0c304302"], :unchanged,
     {:move, "not a box of a move"}},
    {"reloc source slot 192", :in_world, [], {:reloc, 0x24C0, 0x2400}, ["0c304402"], :unchanged,
     {:move, "slot out of range"}},
    {"reloc target slot 48", :in_world, [{0, 3500, 10}], {:reloc, 0x2400, 0x2430}, ["0c304402"], :unchanged,
     {:move, "slot out of range"}},
    {"reloc empty source", :in_world, [], {:reloc, 0x2400, 0x2401}, ["0c304502"], :unchanged,
     {:move, "no item in the source slot"}},
    {"reloc exchange from slot 48", :in_world, [{48, 3500, 10}, {0, 1250, 1}], {:reloc, 0x2430, 0x2400}, ["0c304402"],
     :unchanged, {:move, "slot out of range"}},
    {"reloc onto an unknown item", :in_world, [{0, 3500, 10}, {1, @no_row, 1}], {:reloc, 0x2400, 0x2401}, ["0c304a02"],
     :unchanged, {:move, "the item may not move"}},
    {"reloc of an unknown item", :in_world, [{0, @no_row, 1}], {:reloc, 0x2400, 0x2401}, ["0c304a02"], :unchanged,
     {:move, "the item may not move"}},
    {"split while loading", :loading, [{0, 3500, 10}], {:split, 0x2400, 0x2401, 4}, ["0e304204"], :unchanged,
     {:split, "not in the world"}},
    {"split same slot", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x2400, 4}, ["0e304504"], :unchanged,
     {:split, "source and target are the same slot"}},
    {"split from box 6", :in_world, [{0, 3500, 10}], {:split, 0x1800, 0x2401, 4}, ["0e304602"], :unchanged,
     {:split, "the account storage is not open"}},
    {"split to box 6", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x1801, 4}, ["0e304602"], :unchanged,
     {:split, "the account storage is not open"}},
    {"split from box 8", :in_world, [{0, 3500, 10}], {:split, 0x200A, 0x2401, 4}, ["0e304c04"], :unchanged,
     {:split, "not a box of a move"}},
    {"split to box 5", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x1400, 4}, ["0e304c04"], :unchanged,
     {:split, "not a box of a move"}},
    {"split source slot 192", :in_world, [{0, 3500, 10}], {:split, 0x24C0, 0x2401, 4}, ["0e304504"], :unchanged,
     {:split, "slot out of range"}},
    {"split target slot 48", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x2430, 4}, ["0e304504"], :unchanged,
     {:split, "slot out of range"}},
    {"split empty source", :in_world, [], {:split, 0x2400, 0x2401, 4}, ["0e304804"], :unchanged,
     {:split, "no item in the source slot"}},
    {"split onto an occupied slot (§19.3, s21 line 970)", :in_world, [{0, 3500, 10}, {1, 3500, 5}],
     {:split, 0x2400, 0x2401, 4}, ["0e304604"], :unchanged, {:split, "the target slot is occupied"}},
    {"split lot 0", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x2401, 0}, ["0e304204"], :unchanged,
     {:split, "lot 0 of 10"}},
    {"split lot = the stack (s21: lot ≥ stack)", :in_world, [{0, 3500, 10}], {:split, 0x2400, 0x2401, 10}, ["0e304204"],
     :unchanged, {:split, "lot 10 of 10"}},
    {"split of a weapon", :in_world, [{0, 1250, 1}], {:split, 0x2400, 0x2401, 1}, ["0e304204"], :unchanged,
     {:split, "lot 1 of 1"}}
  ]

  for {{name, _step, _seeds, _packet, _sent, _after, _line}, i} <- Enum.with_index(@table) do
    test("table: #{name}", context, do: table_row!(context, Enum.at(@table, unquote(i))))
  end

  defp table_row!(context, {_name, step, seeds, packet, sent, after_cells, line}) do
    state = state!(context, seeds, step)
    before = cells(context)

    {run, log} = request(state, packet(packet))
    refute run.closed?
    assert Enum.map(run.sent, &hex/1) == Enum.map(sent, &expected_hex(&1, run.state.items))
    assert_stored(context, after_cells, before, state, run)
    assert_line(log, context.c.id, line)
  end

  defp packet({:reloc, from, to}), do: reloc(from, to)
  defp packet({:split, from, to, lot}), do: split(from, to, lot)

  defp expected_hex(hex, _items) when is_binary(hex), do: hex

  defp expected_hex({:cell, {box, slot} = cell, other}, items) do
    {:ok, content} = Items.fetch(items, box, slot)
    hex(Items.cell_change(cell, other, content))
  end

  defp assert_stored(context, :unchanged, before, state, run) do
    assert cells(context) == before
    assert run.state.items == state.items
  end

  defp assert_stored(context, list, _before, _state, run) do
    assert cells(context) == list
    assert loaded(context) == run.state.items
  end

  defp assert_line(log, _id, nil), do: refute(log =~ "refused")

  defp assert_line(log, id, {:move, text}),
    do: assert(log =~ "[debug] Zone: item move refused: character #{id}, #{text}, peer flow-test")

  defp assert_line(log, id, {:split, text}),
    do: assert(log =~ "[debug] Zone: item split refused: character #{id}, #{text}, peer flow-test")

  test "the keys travel with the exchanged instances; the split's new instance has the issued key", context do
    state = state!(context, [{0, 3500, 10}, {1, 1250, 1}])
    before = keys(state.items)
    {run, _log} = request(state, reloc(0x2400, 0x2401))
    assert keys(run.state.items) == %{{9, 0} => before[{9, 1}], {9, 1} => before[{9, 0}]}
    assert keys(loaded(context)) == keys(run.state.items)

    {run, _log} = request(run.state, split(0x2401, 0x2402, 4))
    assert {:ok, %Instance{key: key, lot: 4}} = Items.fetch(run.state.items, 9, 2)
    assert keys(loaded(context))[{9, 2}] == key
    refute key in Map.values(before)
    assert game_log_types() == ["item_split"]
  end

  test "the game log rows of merge and split-and-merge", context do
    state = state!(context, [{0, 3500, 40}, {1, 3500, 30}, {2, 3500, 5}])
    {run, _log} = request(state, reloc(0x2401, 0x2400))
    {_run, _log} = request(run.state, reloc(0x2402, 0x2401))
    assert cells(context) == [{9, 0, 3500, 50}, {9, 1, 3500, 25}]
    assert game_log_types() == ["item_lot_moved", "item_merged"]
  end

  test "stacks over MaxLot (50) are exchanged and never clamped", context do
    state = state!(context, [{0, 3500, 60}, {1, 3500, 60}, {2, 3500, 20}])
    before = keys(state.items)

    # 60 onto 60: exchange
    {run, _log} = request(state, reloc(0x2401, 0x2400))
    assert List.last(run.sent) |> hex() == "0c304102"
    assert cells(context) == [{9, 0, 3500, 60}, {9, 1, 3500, 60}, {9, 2, 3500, 20}]
    assert keys(run.state.items)[{9, 0}] == before[{9, 1}]
    assert keys(run.state.items)[{9, 1}] == before[{9, 0}]

    # 20 onto 60: exchange
    {run, _log} = request(run.state, reloc(0x2402, 0x2400))
    assert cells(context) == [{9, 0, 3500, 20}, {9, 1, 3500, 60}, {9, 2, 3500, 60}]

    # 60 onto 20: split-and-merge of 30
    {run, _log} = request(run.state, reloc(0x2402, 0x2400))
    assert cells(context) == [{9, 0, 3500, 50}, {9, 1, 3500, 60}, {9, 2, 3500, 30}]
    assert loaded(context) == run.state.items
    assert game_log_types() == ["item_lot_moved"]
  end

  test "a dangling BT_Inx: the move refuses with 0x24A, the split with 0x24A then 0x442 (Z04-B3 fixed)", context do
    state = state!(context, [{0, 3500, 10}])
    without_belong_rows!()
    before = cells(context)

    {run, log} = request(state, reloc(0x2400, 0x2401))
    assert Enum.map(run.sent, &hex/1) == ["0c304a02"]
    refute run.closed?
    assert log =~ "[debug] Zone: item move refused: character #{context.c.id}, the item may not move"

    {run, log} = request(state, split(0x2400, 0x2401, 4))
    assert Enum.map(run.sent, &hex/1) == ["0c304a02", "0e304204"]
    refute run.closed?
    assert log =~ "[debug] Zone: item split refused: character #{context.c.id}, the item may not move"
    assert length(String.split(log, "refused")) == 2

    assert cells(context) == before
    assert game_log_types() == []
  end

  # -- choose/5: the branches no client reaches yet (the target may not move back)

  defp instance(slot, lot) do
    row = %{key: slot + 1, box: 9, slot: slot, item_id: 3500, lot: lot, upgrade: 0, expires_at: nil, attributes: %{}}
    items =
      Items.new(%{world_id: 0, account_id: 1, character_id: 2}, %{
        cen: 0,
        hp_stones: 0,
        sp_stones: 0,
        instances: [row]
      })
    {:ok, instance} = Items.fetch(items, 9, slot)
    instance
  end

  test "choose/5: merge when the sum fits" do
    {a, b} = {instance(1, 20), instance(0, 30)}
    assert Zone.ItemMove.choose(a, b, 50, true, {:ok, 5}) == {:ok, {:merge, a, b}}
    assert Zone.ItemMove.choose(a, b, 50, false, :error) == {:ok, {:merge, a, b}}
  end

  test "choose/5: a target at or over MaxLot is exchanged with back?, refused without" do
    for {la, lb} <- [{60, 60}, {20, 60}, {10, 50}] do
      {a, b} = {instance(1, la), instance(0, lb)}
      assert Zone.ItemMove.choose(a, b, 50, true, {:ok, 5}) == {:ok, {:exchange, a, b}}
      assert Zone.ItemMove.choose(a, b, 50, false, {:ok, 5}) == {:error, :not_movable}
    end
  end

  test "choose/5: the split-and-merge with back?, else the whole source to the first empty cell or 0x20A" do
    {a, b} = {instance(1, 30), instance(0, 40)}
    assert Zone.ItemMove.choose(a, b, 50, true, {:ok, 5}) == {:ok, {:lot_move, a, b, 10}}
    assert Zone.ItemMove.choose(a, b, 50, false, {:ok, 5}) == {:ok, {:move, a, {9, 5}}}
    assert Zone.ItemMove.choose(a, b, 50, false, :error) == {:error, :full}
  end

  test "a stored item that differs from the item state closes the connection; nothing is sent", context do
    state = state!(context, [{0, 3500, 10}])
    {1, _} = Persistence.Repo.active().update_all(from(i in Persistence.ItemInstance), set: [lot: 9])

    {run, log} = request(state, reloc(0x2400, 0x2401))
    assert run.closed?
    assert run.sent == []
    assert run.state.items == state.items

    assert log =~
             "[error] Zone: connection closed: item move failed: character #{context.c.id}, " <>
               "the stored items differ from the item state, peer flow-test"

    assert cells(context) == [{9, 0, 3500, 9}]
    assert game_log_types() == []
  end

  test "result/2 of a failed Persistence call: one close, the same state", context do
    state = state!(context, [{0, 3500, 10}])

    assert Zone.ItemMove.result(state, {:failed, 7, :database}) ==
             {state, [{:close, :error, "item move failed: character 7, database failure"}]}

    assert Zone.ItemMove.result(state, {:failed, 7, :mismatch}) ==
             {state, [{:close, :error, "item move failed: character 7, the stored items differ from the item state"}]}
  end
end
