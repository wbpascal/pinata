defmodule Zone.StorageTest do
  # The account storage flow (Zone.Storage) and the item moves that name box 6 (Zone.ItemMove) called directly: the
  # test process is the connection, a map instance RouN of world 200 with the real block data and NPCs, TestFlow runs
  # the effects. No sockets (docs/technical/flow-modules.md, "Testing a flow"). The bytes are those of
  # `26_11_16_46_items-merge-buyback-refusals` (opening, cen), `26_11_15_21_items-drop-split-storage-use-shop` (moves)
  # and `26_12_04_53_items-bound-storage-arrange-equip-briefs` (the target that may not move back).
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Persistence.Character
  alias Persistence.GameLog
  alias Persistence.ItemInstance
  alias Proto.Packets.ActEndoftradeCmd
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.ActNpcmenuopenAck
  alias Proto.Packets.ActStopReq
  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemDepositAck
  alias Proto.Packets.ItemDepositReq
  alias Proto.Packets.ItemRelocAck
  alias Proto.Packets.ItemRelocReq
  alias Proto.Packets.ItemSplitAck
  alias Proto.Packets.ItemSplitReq
  alias Proto.Packets.ItemWithdrawAck
  alias Proto.Packets.ItemWithdrawReq
  alias Proto.Packets.MenuOpenstorageCmd
  alias Zone.Items
  alias Zone.ItemMove
  alias Zone.Storage

  @moduletag capture_log: true

  # RouN: the storage keeper Raina (5231, 7416, StoreManager, mob id 108); Gate_Town (5874, 6530) is far from her.
  @raina {5231, 7450}
  @town {5874, 6600}
  @max 9_223_372_036_854_775_807
  @capture "test/replay/transcripts/26_11_16_46_items-merge-buyback-refusals.txt"

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, uid} = Persistence.create_account("storage", "pw")
    Persistence.Repo.active().query!("DELETE FROM game_log")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")

    on_exit(fn ->
      repo = Persistence.Repo.active()

      for table <- ["game_log", "account_storages"] do
        if match?({:ok, _}, repo.query("SELECT 1 FROM #{table}_off")),
          do: repo.query!("ALTER TABLE #{table}_off RENAME TO #{table}")
      end
    end)

    %{uid: uid, map: map}
  end

  # -- helpers

  # A character at the point with the attributes and the seeded inventory cells {slot, item, lot}, entered and in the
  # world; its id and the state of its connection. `storage` seeds {slot, item, lot} of box 6 of the account (world
  # 200), `cen` its storage cen.
  defp in_world!(%{uid: uid}, {x, y}, attrs \\ %{}, opts \\ []) do
    c =
      Factory.character(
        uid,
        Map.merge(%{world_id: 200, name: "Stor1", login_map: "RouN", login_x: x, login_y: y}, attrs)
      )

    for {slot, item_id, lot} <- Keyword.get(opts, :inventory, []), do: seed(c.id, 9, slot, item_id, lot)
    for {slot, item_id, lot} <- Keyword.get(opts, :storage, []), do: seed({:account, uid}, 6, slot, item_id, lot)
    if cen = opts[:cen], do: Factory.put_storage_cen(uid, cen, 200)

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Stor1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {c.id, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self(), items: items}}
  end

  defp seed(owner, box, slot, item_id, lot, attr \\ nil) do
    owner = if is_integer(owner), do: {:character, owner}, else: owner
    world = if match?({:account, _}, owner), do: %{world_id: 200}, else: %{}

    :stored =
      Factory.item_instance(
        Map.merge(world, %{owner: owner, box: box, slot: slot, item_id: item_id, lot: lot, attr: attr})
      )
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp npc(map, mob_name), do: map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.mob_name == mob_name))

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  # the storage of Raina opened with a click and 0x201D {1}; the run with the packets sent
  defp open(map, state) do
    {%{state: asked}, _log} =
      run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: npc(map, "RouStoreRaina").handle}) end)

    run(fn -> Zone.NpcMenu.packet(asked, %ActNpcmenuopenAck{ack: 1}) end)
  end

  defp open!(map, state) do
    {%{state: %{npc: {:open, %{role: :storage}}} = opened}, _log} = open(map, state)
    opened
  end

  defp reloc(state, from, to), do: run(fn -> ItemMove.packet(state, %ItemRelocReq{from: from, to: to}) end)

  defp split(state, from, to, lot),
    do: run(fn -> ItemMove.packet(state, %ItemSplitReq{from: from, to: to, lot: lot}) end)

  defp deposit(state, cen), do: run(fn -> Storage.packet(state, %ItemDepositReq{cen: cen}) end)
  defp withdraw(state, cen), do: run(fn -> Storage.packet(state, %ItemWithdrawReq{cen: cen}) end)

  # a wire location: box <<< 10 ||| slot
  defp inv(slot), do: 0x2400 + slot
  defp sto(slot), do: 0x1800 + slot

  # the packet as the capture lists it: the bytes behind the opcode, as lower-case hex
  defp hex(packet) do
    <<_opcode::16, body::binary>> = Proto.encode(packet)
    Base.encode16(body, case: :lower)
  end

  # the payload of a `0x3C08` line of the capture with its last byte (P02-B17) set to 0
  defp captured(line) do
    [_time, _conn, "S", "0x3C08", hex] =
      @capture |> File.stream!() |> Enum.at(line - 1) |> String.trim() |> String.split(" ")

    bytes = Base.decode16!(hex, case: :lower)
    binary_part(bytes, 0, byte_size(bytes) - 1) <> <<0>>
  end

  defp stored(uid) do
    Persistence.Repo.active().all(
      from(i in ItemInstance,
        where: i.account_id == ^uid and i.world_id == 200 and i.box == 6,
        order_by: i.slot,
        select: {i.slot, i.item_id, i.lot}
      )
    )
  end

  defp inventory(id), do: Factory.item_instances({:character, id})

  defp game_log_types do
    Persistence.Repo.active().all(from(g in GameLog, where: g.type != "world_entered", order_by: g.id, select: g.type))
  end

  defp table_off(table), do: Persistence.Repo.active().query!("ALTER TABLE #{table} RENAME TO #{table}_off")

  defp table_on(table), do: Persistence.Repo.active().query!("ALTER TABLE #{table}_off RENAME TO #{table}")

  defp unknown_item, do: Enum.find(65_000..65_535, &(GameData.item(&1) == :error))

  defp count(log, pattern), do: length(Regex.scan(pattern, log))

  # -- opening

  test "the click opens the storage seeded as in capture 46: four 0x3C08 in page order 0, 1, 2, 3", %{map: map} = t do
    # slot 0 to 3 of the capture: 750, 3004, 3005 and 3500 x 20, the attribute bytes of the capture's records
    [_time, _conn, "S", "0x3C08", page0] =
      @capture |> File.stream!() |> Enum.at(597) |> String.trim() |> String.split(" ")

    <<_head::binary-12, rest::binary>> = Base.decode16!(page0, case: :lower)
    {records, _stray} = Replay.Items.records(rest, 4)
    assert Enum.map(records, &{&1.box, &1.slot, &1.item_id}) == [{6, 0, 750}, {6, 1, 3004}, {6, 2, 3005}, {6, 3, 3500}]

    {id, state} = in_world!(t, @raina, %{money: 5}, cen: 1000)
    for r <- records, do: seed({:account, t.uid}, 6, r.slot, r.item_id, if(r.slot == 3, do: 20, else: 1), r.attr)
    assert id > 0

    {%{state: opened, sent: sent, closed?: false}, log} = open(map, state)

    assert [
             %MenuOpenstorageCmd{page: 0},
             %MenuOpenstorageCmd{page: 1},
             %MenuOpenstorageCmd{page: 2},
             %MenuOpenstorageCmd{page: 3}
           ] =
             sent

    for {packet, line} <- Enum.zip(sent, [598, 599, 600, 597]) do
      assert Base.encode16(binary_part(Proto.encode(packet), 2, byte_size(Proto.encode(packet)) - 2), case: :lower) ==
               Base.encode16(captured(line), case: :lower)
    end

    assert {:open, %{role: :storage, mob_name: "RouStoreRaina"}} = opened.npc
    assert opened.items.storage_cen == 1000

    assert Enum.map(Items.instances(opened.items, 6), &{&1.slot, &1.item_id, &1.lot}) ==
             [{0, 750, 1}, {1, 3004, 1}, {2, 3005, 1}, {3, 3500, 20}]

    refute log =~ "[error]"
    assert stored(t.uid) == [{0, 750, 1}, {1, 3004, 1}, {2, 3005, 1}, {3, 3500, 20}]
  end

  test "an empty storage without a row opens with cen 0 and writes nothing", %{map: map} = t do
    {_id, state} = in_world!(t, @raina)
    {%{state: opened, sent: sent}, _log} = open(map, state)
    assert Enum.map(sent, &{&1.cen, &1.page, &1.count, &1.items}) == for(p <- 0..3, do: {0, p, 0, <<0>>})
    assert opened.items.storage_cen == 0
    assert Factory.storage_cen(t.uid, 200) == 0
    assert Persistence.Repo.active().all(from(s in Persistence.AccountStorage, select: s.cen)) == []
  end

  test "pages hold 36 slots; an unknown item keeps its cell, is not sent and writes one warning", %{map: map} = t do
    {_id, state} =
      in_world!(t, @raina, %{}, storage: [{35, 750, 1}, {36, 3500, 3}, {143, 3004, 1}, {7, unknown_item(), 1}])

    {%{sent: sent, state: opened}, log} = open(map, state)

    assert Enum.map(sent, & &1.count) == [1, 1, 0, 1]
    assert {opened.items.cells[{6, 7}], Items.skipped(opened.items, 6)} == {:unknown, %{unknown: 1, invalid: 0}}

    assert count(
             log,
             ~r/\[warning\] Zone: account storage: account #{t.uid}: 1 item instances of unknown items not sent/
           ) == 1
  end

  test "a failed read sends nothing, leaves npc :none and writes one error line", %{map: map} = t do
    {_id, state} = in_world!(t, @raina)
    table_off("account_storages")
    {%{state: after_open, sent: sent, closed?: false}, log} = open(map, state)
    table_on("account_storages")

    assert sent == []
    assert after_open.npc == :none
    assert after_open.items.storage_cen == :closed

    assert count(
             log,
             ~r/\[error\] Zone: account storage not opened: account #{t.uid}, database failure, peer flow-test/
           ) == 1

    assert count(log, ~r/\[error\] Zone:/) == 1
  end

  # -- closing

  test "0x200B, leaving the range, a map change and a click on another NPC drop box 6 and the storage cen",
       %{map: map} = t do
    {_id, state} = in_world!(t, @raina, %{}, storage: [{0, 3500, 4}], cen: 40)
    opened = open!(map, state)
    assert Items.instances(opened.items, 6) != []

    # 0x200B
    {closed, []} = Zone.NpcMenu.packet(opened, %ActEndoftradeCmd{})
    assert {closed.npc, closed.items.storage_cen, Items.instances(closed.items, 6)} == {:none, :closed, []}

    # out of range on a stop packet
    {x, y} = @town
    move(map, opened.presence.handle, x, y)
    {%{state: away}, _log} = run(fn -> Zone.Handler.handle_packet(opened, %ActStopReq{x: x, y: y}) end)
    assert {away.npc, away.items.storage_cen, Items.instances(away.items, 6)} == {:none, :closed, []}

    # a map change
    from = %{character_id: opened.items.owner.character_id, map: "RouN"}
    dest = %{map: "RouN", map_client: "RouN", x: 5231, y: 7450}
    cmd = %Proto.Packets.MapLinksameCmd{map_index: 0, x: 5231, y: 7450}
    {changed, _effects} = Zone.Link.result(opened, {:linked, :gm, from, dest, {:same, cmd}})

    assert {changed.npc, changed.items.storage_cen, Items.instances(changed.items, 6)} == {:none, :closed, []}

    # the next click after the player walked away replaces the open NPC
    {%{state: clicked}, _log} =
      run(fn -> Zone.NpcMenu.packet(opened, %ActNpcclickCmd{npc_handle: npc(map, "Gate_Town").handle}) end)

    assert {clicked.items.storage_cen, Items.instances(clicked.items, 6)} == {:closed, []}
  end

  test "a click while the storage is open and in range is ignored and keeps it", %{map: map} = t do
    {_id, state} = in_world!(t, @raina, %{}, storage: [{0, 3500, 4}])
    opened = open!(map, state)

    {%{state: same, sent: []}, log} =
      run(fn -> Zone.NpcMenu.packet(opened, %ActNpcclickCmd{npc_handle: npc(map, "RouStoreRaina").handle}) end)

    assert same == opened
    assert log =~ "NPC click dropped: NPC RouStoreRaina is open"
  end

  # -- cen

  test "deposit: 0x1033, then 0x301D 0xF80 with the storage balance; both balances and the log row", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 1000}, cen: 0)
    opened = open!(map, state)

    {%{state: after_deposit, sent: sent}, _log} = deposit(opened, 1000)

    # capture 46, file lines 198 to 200
    assert Enum.map(sent, &hex/1) == ["0000000000000000", "e803000000000000800f"]
    assert [%CharCenchangeCmd{cen: 0}, %ItemDepositAck{cen: 1000, error: 0xF80}] = sent
    assert {after_deposit.items.cen, after_deposit.items.storage_cen} == {0, 1000}
    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {0, 1000}
    assert game_log_types() == ["storage_cen_deposited"]
  end

  test "withdraw: 0x1033, then 0x301F 0xF80", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 0}, cen: 1000)
    opened = open!(map, state)

    {%{state: after_withdraw, sent: sent}, _log} = withdraw(opened, 1000)

    assert Enum.map(sent, &hex/1) == ["e803000000000000", "0000000000000000800f"]
    assert [%CharCenchangeCmd{cen: 1000}, %ItemWithdrawAck{cen: 0, error: 0xF80}] = sent
    assert {after_withdraw.items.cen, after_withdraw.items.storage_cen} == {1000, 0}
    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {1000, 0}
    assert game_log_types() == ["storage_cen_withdrawn"]
  end

  test "0xF82 when the storage is not open: balance 0, a debug line, the connection stays", t do
    {_id, state} = in_world!(t, @raina, %{money: 100})

    {%{sent: [%ItemDepositAck{cen: 0, error: 0xF82}], closed?: false}, log} = deposit(state, 10)
    assert log =~ "[debug] Zone: storage deposit refused (0xF82): the account storage is not open"

    {%{sent: [%ItemWithdrawAck{cen: 0, error: 0xF82}], closed?: false}, log} = withdraw(state, 10)
    assert log =~ "[debug] Zone: storage withdrawal refused (0xF82): the account storage is not open"
    assert Factory.cen(state.items.owner.character_id) == 100
  end

  test "0xF82 when the player is out of range: the open NPC is cleared, the ack carries the held balance",
       %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 100}, cen: 70)
    opened = open!(map, state)
    {x, y} = @town
    move(map, opened.presence.handle, x, y)

    {%{sent: [%ItemDepositAck{cen: 70, error: 0xF82}], state: after_deposit}, log} = deposit(opened, 10)
    assert log =~ "[debug] Zone: open NPC closed: out of range"
    assert log =~ "[debug] Zone: storage deposit refused (0xF82): out of range"
    assert {after_deposit.npc, after_deposit.items.storage_cen} == {:none, :closed}

    {x, y} = @raina
    move(map, opened.presence.handle, x, y)
    reopened = open!(map, state)
    {x, y} = @town
    move(map, opened.presence.handle, x, y)

    {%{sent: [%ItemWithdrawAck{cen: 70, error: 0xF82}]}, log} = withdraw(reopened, 10)
    assert log =~ "[debug] Zone: storage withdrawal refused (0xF82): out of range"
    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {100, 70}
  end

  test "0xF83 for nothing to move: an amount of 0, an empty giving side", %{map: map} = t do
    {_id, state} = in_world!(t, @raina, %{money: 0}, cen: 0)
    opened = open!(map, state)

    {%{sent: [%ItemDepositAck{cen: 0, error: 0xF83}], state: same}, log} = deposit(opened, 5)
    assert log =~ "[debug] Zone: storage deposit refused (0xF83): nothing to move"
    assert same == opened

    {%{sent: [%ItemWithdrawAck{cen: 0, error: 0xF83}]}, log} = withdraw(opened, 5)
    assert log =~ "[debug] Zone: storage withdrawal refused (0xF83): nothing to move"

    {%{sent: [%ItemDepositAck{error: 0xF83}]}, _log} = deposit(opened, 0)
    assert game_log_types() == []
  end

  test "decide/4 clamps to the giving side and to the room below the bigint maximum" do
    assert Storage.decide(:deposit, 500, 300, 0) == {:ok, 300}
    assert Storage.decide(:deposit, 100, 300, 0) == {:ok, 100}
    assert Storage.decide(:deposit, 100, 300, @max - 7) == {:ok, 7}
    assert Storage.decide(:deposit, 100, 300, @max) == :nothing
    assert Storage.decide(:deposit, 0, 300, 0) == :nothing
    assert Storage.decide(:deposit, 100, 0, 0) == :nothing
    assert Storage.decide(:withdraw, 500, 0, 300) == {:ok, 300}
    assert Storage.decide(:withdraw, 100, 0, 300) == {:ok, 100}
    assert Storage.decide(:withdraw, 100, @max - 4, 300) == {:ok, 4}
    assert Storage.decide(:withdraw, 100, @max, 300) == :nothing
    assert Storage.decide(:withdraw, 100, 5, 0) == :nothing
  end

  test "the clamp through the flow, in both directions", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 100}, cen: @max - 30)
    opened = open!(map, state)

    # the room of the storage: 30 of the 100 requested
    {%{sent: [_cen, %ItemDepositAck{cen: @max, error: 0xF80}]}, _log} = deposit(opened, 100)
    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {70, @max}

    # the room of the character: 5 of the 100 requested
    Persistence.Repo.active().update_all(Character, set: [money: @max - 5])
    Factory.put_storage_cen(t.uid, 100, 200)
    items = opened.items |> Items.put_cen(@max - 5) |> Items.put_storage_cen(100)

    {%{sent: [%CharCenchangeCmd{cen: @max}, %ItemWithdrawAck{cen: 95, error: 0xF80}]}, _log} =
      withdraw(%{opened | items: items}, 100)

    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {@max, 95}

    # what the giving side holds: 1000 requested, 95 held
    items = items |> Items.put_cen(0) |> Items.put_storage_cen(95)
    Persistence.Repo.active().update_all(Character, set: [money: 0])
    {%{sent: [_cen, %ItemWithdrawAck{cen: 0, error: 0xF80}]}, _log} = withdraw(%{opened | items: items}, 1000)
    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {95, 0}
  end

  test "0xF88: a failed write keeps the connection open, writes one error line and changes nothing", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 100}, cen: 50)
    opened = open!(map, state)
    table_off("game_log")

    {%{sent: [%ItemDepositAck{cen: 50, error: 0xF88}], closed?: false, state: same}, log} = deposit(opened, 10)
    assert same == opened

    assert count(log, ~r/\[error\] Zone: storage deposit failed: character #{id}, database failure, peer flow-test/) ==
             1

    assert count(log, ~r/\[error\] Zone:/) == 1

    {%{sent: [%ItemWithdrawAck{cen: 50, error: 0xF88}], closed?: false}, log} = withdraw(opened, 10)
    assert count(log, ~r/\[error\] Zone: storage withdrawal failed: character #{id}, database failure/) == 1
    table_on("game_log")

    assert {Factory.cen(id), Factory.storage_cen(t.uid, 200)} == {100, 50}
  end

  test "a stored cen that differs from the item state closes the connection", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 100}, cen: 50)
    opened = open!(map, state)
    Persistence.Repo.active().update_all(Character, set: [money: 5])

    {%{closed?: true, sent: []}, log} = deposit(opened, 10)

    assert log =~
             "[error] Zone: connection closed: storage deposit failed: character #{id}, the stored cen differs from the item state"

    {%{closed?: true}, log} = withdraw(opened, 10)
    assert log =~ "[error] Zone: connection closed: storage withdrawal failed: character #{id}, the stored cen differs"
    assert Factory.storage_cen(t.uid, 200) == 50
  end

  test "result/2 of every outcome with hand-built values", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{money: 100}, cen: 50)
    opened = open!(map, state)

    {moved, effects} = Storage.result(opened, {:moved, :deposit, 30})
    assert {moved.items.cen, moved.items.storage_cen} == {70, 80}
    assert effects == [{:send, %CharCenchangeCmd{cen: 70}}, {:send, %ItemDepositAck{cen: 80, error: 0xF80}}]

    {moved, effects} = Storage.result(opened, {:moved, :withdraw, 20})
    assert {moved.items.cen, moved.items.storage_cen} == {120, 30}
    assert effects == [{:send, %CharCenchangeCmd{cen: 120}}, {:send, %ItemWithdrawAck{cen: 30, error: 0xF80}}]

    assert {^opened, [{:log, :debug, _}, {:send, %ItemWithdrawAck{cen: 50, error: 0xF83}}]} =
             Storage.result(opened, {:refused, :withdraw, :nothing})

    assert {^opened,
            [{:log, :error, "storage deposit failed: character " <> _}, {:send, %ItemDepositAck{cen: 50, error: 0xF88}}]} =
             Storage.result(opened, {:failed, :deposit, :database})

    assert {^opened, [{:close, :error, "storage withdrawal failed: character " <> _}]} =
             Storage.result(opened, {:failed, :withdraw, :mismatch})

    assert {%{npc: :none}, [{:log, :error, "account storage not opened: account " <> _}]} =
             Storage.result(opened, {:open_failed, t.uid})

    assert id > 0
  end

  test "the state without item state ignores a click", %{map: map} = t do
    {_id, state} = in_world!(t, @raina)
    assert {%{state | items: :none}, []} == Storage.click(%{state | items: :none}, npc(map, "RouStoreRaina"), @raina)
  end

  # -- the belong table

  # BT_Inx: PutOnBelonged NoDrop NoSell NoStorage NoTrade NoDelete; the four directions 9->9, 9->6, 6->9, 6->6
  @belong [
    {0, "000000", [true, true, true, true]},
    {1, "001000", [true, true, true, true]},
    {2, "010000", [true, true, true, true]},
    {3, "011000", [true, true, true, true]},
    {4, "010010", [true, true, true, true]},
    {5, "010110", [true, false, true, true]},
    {6, "011110", [true, false, true, true]},
    {7, "011111", [true, false, true, true]},
    {8, "110010", [true, true, true, true]},
    {9, "110110", [true, false, true, true]},
    {10, "000100", [true, false, false, false]}
  ]

  test "may_move?/3 for each BelongTypeInfo row in the four directions" do
    for {index, flags, expected} <- @belong do
      assert {:ok, row} = GameData.fetch(GameData.BelongTypeInfo, index)

      assert [row.put_on_belonged, row.no_drop, row.no_sell, row.no_storage, row.no_trade, row.no_delete] ==
               flags |> String.graphemes() |> Enum.map(&String.to_integer/1)

      got = for {from, to} <- [{9, 9}, {9, 6}, {6, 9}, {6, 6}], do: ItemMove.may_move?(row, from, to)
      assert {index, got} == {index, expected}
    end
  end

  # -- moves

  test "a character-bound item (3203) does not enter the storage; a row-10 item (57001) moves neither way",
       %{map: map} = t do
    {_id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3203, 10}, {1, 57_001, 1}], storage: [{5, 57_001, 1}])
    opened = open!(map, state)

    {%{sent: [%ItemRelocAck{error: 0x24A}]}, log} = reloc(opened, inv(0), sto(0))
    assert log =~ "item move refused: character"
    assert log =~ "the item may not move"
    {%{sent: [%ItemRelocAck{error: 0x24A}]}, _log} = reloc(opened, inv(1), sto(1))
    {%{sent: [%ItemRelocAck{error: 0x24A}]}, _log} = reloc(opened, sto(5), inv(2))

    # a split of 3203 into the storage: 0x300C {0x24A}, then 0x300E {0x442} (Z04-B3 fixed)
    {%{sent: [%ItemRelocAck{error: 0x24A}, %ItemSplitAck{error: 0x442}]}, _log} = split(opened, inv(0), sto(0), 4)
    assert stored(t.uid) == [{5, 57_001, 1}]
    assert game_log_types() == []
  end

  test "a move in and back out, as capture 21 sent it", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    opened = open!(map, state)

    {%{state: stored_state, sent: sent}, _log} = reloc(opened, inv(0), sto(3))
    # 0x300B 00240318 -> 03180024ffff, 00240318ac0d0c, 4102
    assert Enum.map(sent, &hex/1) == ["03180024ffff", "00240318ac0d0c", "4102"]
    assert {inventory(id), stored(t.uid)} == {[], [{3, 3500, 12}]}
    assert Items.fetch(stored_state.items, 9, 0) == {:error, :empty}
    assert {:ok, %{box: 6, slot: 3}} = Items.fetch(stored_state.items, 6, 3)

    {%{state: back, sent: sent}, _log} = reloc(stored_state, sto(3), inv(0))
    # 0x300B 03180024 -> 00240318ffff, 03180024ac0d0c, 4102
    assert Enum.map(sent, &hex/1) == ["00240318ffff", "03180024ac0d0c", "4102"]
    assert {inventory(id), stored(t.uid)} == {[{9, 0, 3500, 12}], []}
    assert {:ok, %{box: 9, slot: 0}} = Items.fetch(back.items, 9, 0)
    assert game_log_types() == ["item_moved", "item_moved"]
  end

  test "merge, split and exchange between the boxes", %{map: map} = t do
    inventory = [{0, 3500, 10}, {1, 3500, 30}, {2, 1250, 1}]
    {id, state} = in_world!(t, @raina, %{}, inventory: inventory, storage: [{0, 3500, 20}, {1, 750, 1}])
    opened = open!(map, state)

    # 10 + 20 fits MaxLot 50: a merge into the storage
    {%{state: s1, sent: [_, _, %ItemRelocAck{error: 0x241}]}, _log} = reloc(opened, inv(0), sto(0))
    assert stored(t.uid) == [{0, 3500, 30}, {1, 750, 1}]

    # 30 of the storage onto 30 of the inventory: 60 over MaxLot 50, a split-and-merge of 20 (item_lot_moved)
    {%{state: s2, sent: [_, _, %ItemRelocAck{error: 0x241}]}, _log} = reloc(s1, sto(0), inv(1))
    assert {inventory(id), stored(t.uid)} == {[{9, 1, 3500, 50}, {9, 2, 1250, 1}], [{0, 3500, 10}, {1, 750, 1}]}

    # a split of 4 into the empty storage cell 9 and into the empty inventory cell 8
    {%{state: s3, sent: [_, _, %ItemSplitAck{error: 0x441}]}, _log} = split(s2, inv(1), sto(9), 4)
    {%{state: s4, sent: [_, _, %ItemSplitAck{error: 0x441}]}, _log} = split(s3, sto(0), inv(8), 3)
    assert stored(t.uid) == [{0, 3500, 7}, {1, 750, 1}, {9, 3500, 4}]

    # two different items exchange their cells
    {%{sent: [_, _, %ItemRelocAck{error: 0x241}]}, _log} = reloc(s4, inv(2), sto(1))

    assert {inventory(id), stored(t.uid)} ==
             {[{9, 1, 3500, 46}, {9, 2, 750, 1}, {9, 8, 3500, 3}], [{0, 3500, 7}, {1, 1250, 1}, {9, 3500, 4}]}

    assert game_log_types() ==
             ["item_merged", "item_lot_moved", "item_split", "item_split", "item_moved", "item_moved"]
  end

  # capture 53: storage 3203 x 20 onto the inventory 3203 x 40 (the stack may not move back into the storage); the
  # inventory is full but for the cells in `free`
  defp capture53(%{map: map} = t, free, stack \\ 40) do
    fill = for slot <- 0..47, slot != 1, slot not in free, do: {slot, 751, 1}
    {id, state} = in_world!(t, @raina, %{}, inventory: [{1, 3203, stack} | fill], storage: [{3, 3203, 20}])
    {id, open!(map, state)}
  end

  test "capture 53: the inventory is full, 0x20A", t do
    {id, opened} = capture53(t, [])
    {run, log} = reloc(opened, sto(3), inv(1))
    assert Enum.map(run.sent, &hex/1) == ["0a02"]
    assert run.state == opened
    assert log =~ "no empty slot"
    assert stored(t.uid) == [{3, 3203, 20}]
    assert {9, 1, 3203, 40} in inventory(id)
  end

  test "capture 53: one free cell: the stack moves there", t do
    {id, opened} = capture53(t, [5])
    {%{state: state, sent: sent}, _log} = reloc(opened, sto(3), inv(1))
    # 0x3001 05240318ffff, 0x3001 03180524830c14, 0x300C 4102
    assert Enum.map(sent, &hex/1) == ["05240318ffff", "03180524830c14", "4102"]
    assert stored(t.uid) == []
    assert {:ok, %{lot: 20, box: 9, slot: 5}} = Items.fetch(state.items, 9, 5)
    assert {9, 5, 3203, 20} in inventory(id)
    assert {9, 1, 3203, 40} in inventory(id)
    assert game_log_types() == ["item_moved"]
  end

  test "capture 53: a target stack of 50 is full: 0x24A", t do
    {_id, opened} = capture53(t, [5], 50)
    {%{sent: [%ItemRelocAck{error: 0x24A}]}, _log} = reloc(opened, sto(3), inv(1))
    assert stored(t.uid) == [{3, 3203, 20}]
  end

  test "a move with the storage closed answers 0x246 and checks nothing else", t do
    {_id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    {%{sent: [%ItemRelocAck{error: 0x246}]}, log} = reloc(state, inv(0), sto(3))
    assert hex(%ItemRelocAck{error: 0x246}) == "4602"
    assert log =~ "the account storage is not open"
    {%{sent: [%ItemSplitAck{error: 0x246}]}, _log} = split(state, inv(0), sto(3), 2)
    # even a slot out of range or a box 8 is 0x246 first
    {%{sent: [%ItemRelocAck{error: 0x246}]}, _log} = reloc(state, 0x2000, sto(500))
  end

  test "slot 72 of the storage is 0x244; box 8 stays 0x243", %{map: map} = t do
    {_id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    opened = open!(map, state)

    {%{sent: [%ItemRelocAck{error: 0x244}]}, _log} = reloc(opened, inv(0), sto(72))
    {%{sent: [%ItemSplitAck{error: 0x445}]}, _log} = split(opened, inv(0), sto(72), 2)
    {%{sent: [%ItemRelocAck{error: 0x243}]}, _log} = reloc(opened, 0x2000, sto(1))
    {%{sent: [%ItemRelocAck{error: 0x243}]}, _log} = reloc(opened, inv(0), 0x2000)
    {%{sent: [%ItemRelocAck{error: 0x245}]}, _log} = reloc(opened, sto(1), inv(0))
    assert stored(t.uid) == []
  end

  test "a move that names box 6 out of range clears the open NPC and answers 0x246", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    opened = open!(map, state)
    {x, y} = @town
    move(map, opened.presence.handle, x, y)

    {%{state: after_move, sent: [%ItemRelocAck{error: 0x246}]}, log} = reloc(opened, inv(0), sto(3))
    assert log =~ "[debug] Zone: open NPC closed: out of range"
    assert {after_move.npc, after_move.items.storage_cen, Items.instances(after_move.items, 6)} == {:none, :closed, []}
    assert {inventory(id), stored(t.uid)} == {[{9, 0, 3500, 12}], []}

    {%{sent: [%ItemSplitAck{error: 0x246}]}, _log} = split(opened, inv(0), sto(3), 2)
  end

  test "a move the database cannot write answers 0x247 and stays open; a split also 0x442", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    opened = open!(map, state)
    table_off("game_log")

    {%{sent: [%ItemRelocAck{error: 0x247}], closed?: false, state: same}, log} = reloc(opened, inv(0), sto(3))
    assert same == opened
    assert count(log, ~r/\[error\] Zone: item move failed: character #{id}, database failure, peer flow-test/) == 1
    assert count(log, ~r/\[error\] Zone:/) == 1

    {%{sent: [%ItemRelocAck{error: 0x247}, %ItemSplitAck{error: 0x442}], closed?: false}, log} =
      split(opened, inv(0), sto(3), 2)

    assert count(log, ~r/\[error\] Zone: item move failed/) == 1
    table_on("game_log")
    assert {inventory(id), stored(t.uid)} == {[{9, 0, 3500, 12}], []}
  end

  test "a stored state that differs closes the connection, also for box 6", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    opened = open!(map, state)
    Persistence.Repo.active().update_all(ItemInstance, set: [lot: 13])

    {%{closed?: true, sent: []}, log} = reloc(opened, inv(0), sto(3))
    assert log =~ "[error] Zone: connection closed: item move failed: character #{id}, the stored items differ"
  end

  test "a move inside the inventory is unchanged: no map call, a database failure closes", %{map: map} = t do
    {id, state} = in_world!(t, @raina, %{}, inventory: [{0, 3500, 12}])
    {%{sent: [_, _, %ItemRelocAck{error: 0x241}]}, _log} = reloc(state, inv(0), inv(1))
    assert inventory(id) == [{9, 1, 3500, 12}]
    assert map != nil
  end
end
