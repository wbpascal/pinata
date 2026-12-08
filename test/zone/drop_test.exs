defmodule Zone.DropTest do
  # The drop flow (Zone.Drop) called directly: the test process is the connection, a map instance RouN of world 200
  # with the real block data, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a
  # flow").
  use ExUnit.Case, async: false

  import Bitwise

  alias Proto.Packets.BriefinfoDropeditemCmd
  alias Proto.Packets.ItemBreakfailCmd
  alias Proto.Packets.ItemBreaksuccessCmd
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemDropAck
  alias Proto.Packets.ItemDropReq
  alias Proto.Packets.MenuServermenuAck
  alias Proto.Packets.MenuServermenuReq

  @moduletag capture_log: true

  # RouN, where the captured drop happened (CanItem 1)
  @spot {7238, 8952}

  # item IDs (original-data): LeatherBoots (belong 0), BestLowHpPotion (MaxLot 50), PutOn_ClearKit01 (NoDrop,
  # deletable), Q_ElementalStone (NoDrop, NoDelete)
  @boots 0
  @potion 3500
  @kit 2530
  @stone 3487

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("drop", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character with its inventory items (`{slot, item_id, lot}`, box 9) at the point, entered and in the world.
  defp in_world!(%{uid: uid}, items, map \\ "RouN", point \\ @spot) do
    {x, y} = point
    c = Factory.character(uid, %{world_id: 200, name: "Drop1", login_map: map, login_x: x, login_y: y})

    for {slot, item_id, lot} <- items,
        do:
          Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Drop1",
      map: map
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self(), items: items}}
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp drop(state, box, slot, lot \\ 1),
    do: run(fn -> Zone.Drop.packet(state, %ItemDropReq{slot: box <<< 10 ||| slot, lot: lot, x: 0, y: 0}) end)

  defp answer(state, reply), do: run(fn -> Zone.Drop.packet(state, %MenuServermenuAck{reply: reply}) end)

  defp stored(p), do: Persistence.load_items(200, p.character_id |> account_of(), p.character_id)

  defp account_of(character_id) do
    [[uid]] = Persistence.Repo.active().query!("SELECT account_id FROM characters WHERE id = #{character_id}").rows
    uid
  end

  defp log_types(p) do
    sql = "SELECT type FROM game_log WHERE character_id = #{p.character_id} AND type LIKE 'item_%' ORDER BY id"
    for [type] <- Persistence.Repo.active().query!(sql).rows, do: type
  end

  defp position(map, handle) do
    %{x: x, y: y} = Map.fetch!(:sys.get_state(map).players, handle)
    {x, y}
  end

  defp ack(code), do: %ItemDropAck{error: code}
  defp emptied(slot), do: Zone.Items.cell_change({9, slot}, {9, slot}, :empty)

  # -- the checks of 0x3007, in the original's order

  test "check 2: a mini-house box is 0x30E, any other box but 8 and 9 is 0x303", t do
    {_p, state} = in_world!(t, [])

    for box <- [3, 13, 14, 16] do
      assert {%{sent: [%ItemDropAck{error: 0x30E}], state: ^state}, ""} = drop(state, box, 0)
    end

    for box <- [0, 1, 6, 10, 15, 63] do
      assert {%{sent: [%ItemDropAck{error: 0x303}], state: ^state}, ""} = drop(state, box, 0)
    end
  end

  test "check 3: an empty cell, an unknown and an unreadable instance are 0x303", t do
    {_p, state} = in_world!(t, [])
    assert {%{sent: [%ItemDropAck{error: 0x303}]}, _log} = drop(state, 9, 4)

    state = %{state | items: %{state.items | cells: %{{9, 4} => :unknown, {9, 5} => :invalid}}}
    assert {%{sent: [%ItemDropAck{error: 0x303}]}, _log} = drop(state, 9, 4)
    assert {%{sent: [%ItemDropAck{error: 0x303}]}, _log} = drop(state, 9, 5)
  end

  test "check 4: NoDrop and NoDelete is 0x30D; NoDrop outside the inventory is 0x30D", t do
    {_p, state} = in_world!(t, [{0, @stone, 1}, {1, @kit, 1}])
    assert {%{sent: [%ItemDropAck{error: 0x30D}]}, _log} = drop(state, 9, 0)

    {:ok, kit} = Zone.Items.fetch(state.items, 9, 1)
    worn = %{state | items: %{state.items | cells: %{{8, 1} => %{kit | box: 8}}}}
    assert {%{sent: [%ItemDropAck{error: 0x30D}]}, _log} = drop(worn, 8, 1)
  end

  test "check 4: NoDrop but deletable opens the first destroy menu; with a menu open 0x13C1", %{map: map} = t do
    {p, state} = in_world!(t, [{1, @kit, 3}])
    at = position(map, p.handle)
    {:ok, kit} = Zone.Items.fetch(state.items, 9, 1)

    {%{sent: [menu, %ItemDropAck{error: 0x301}], state: opened}, _log} = drop(state, 9, 1, 3)
    assert menu == Zone.Drop.menu(:destroy_first, at)
    assert menu.title == "If you discard this item, it will automatically be destroyed."
    assert opened.menu == {:item, :destroy_first, kit, at}

    assert {%{sent: [%ItemDropAck{error: 0x13C1}], state: ^opened}, _log} = drop(opened, 9, 1, 3)
  end

  test "check 5: a part of a stack is 0x303 without a menu, also with a menu open; a larger lot is accepted", t do
    {_p, state} = in_world!(t, [{2, @potion, 10}])
    assert {%{sent: [%ItemDropAck{error: 0x303}], state: %{menu: :none}}, _log} = drop(state, 9, 2, 9)

    {%{sent: [%MenuServermenuReq{}, %ItemDropAck{error: 0x301}], state: opened}, _log} = drop(state, 9, 2, 11)
    assert {%{sent: [%ItemDropAck{error: 0x303}]}, _log} = drop(opened, 9, 2, 9)
  end

  test "check 6: the drop menu at the player's position and 0x301; with a menu open 0x13C1", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    at = position(map, p.handle)
    {:ok, boots} = Zone.Items.fetch(state.items, 9, 4)

    {%{sent: [menu, %ItemDropAck{error: 0x301}], state: opened}, ""} = drop(state, 9, 4)
    assert menu == Zone.Drop.menu(:drop, at)

    assert %MenuServermenuReq{title: "Do you want to discard the item?", npc_handle: 0xFFFF, limit_range: 1000} = menu
    assert Enum.map(menu.menus, &{&1.reply, &1.string}) == [{0, "OK"}, {1, "Cancel"}]
    assert opened.menu == {:item, :drop, boots, at}

    assert {%{sent: [%ItemDropAck{error: 0x13C1}]}, _log} = drop(opened, 9, 4)
    gate = %{state | menu: {%{map: "RouN", map_client: "RouN", x: 1, y: 1}, at, "Gate"}}
    assert {%{sent: [%ItemDropAck{error: 0x13C1}]}, _log} = drop(gate, 9, 4)
  end

  test "a droppable worn item is 0x302 with a debug line", t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {:ok, boots} = Zone.Items.fetch(state.items, 9, 4)
    worn = %{state | items: %{state.items | cells: %{{8, 21} => %{boots | box: 8, slot: 21}}}}

    {%{sent: [%ItemDropAck{error: 0x302}]}, log} = drop(worn, 8, 21)

    assert log =~
             "[debug] Zone: item drop refused: character #{p.character_id}: a worn item cannot be dropped yet, peer flow-test"
  end

  test "check 1 comes first: on a map with CanItem 0 an empty cell is 0x30E", t do
    eld =
      start_supervised!({Zone.MapInstance, {200, "EldPri", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "EldPri")

    assert [%{can_item: 0} | _] = GameData.lookup(GameData.FieldList, :map_id_client, "EldPri")
    assert [%{can_item: 1} | _] = GameData.lookup(GameData.FieldList, :map_id_client, "RouN")
    {:ok, info} = GameData.fetch(GameData.MapInfo, "EldPri")
    {_p, state} = in_world!(t, [{4, @boots, 1}], "EldPri", {info.regen_x, info.regen_y})
    assert map_size(:sys.get_state(eld).players) == 1

    assert {%{sent: [%ItemDropAck{error: 0x30E}]}, _log} = drop(state, 9, 0)
    assert {%{sent: [%ItemDropAck{error: 0x30E}]}, _log} = drop(state, 9, 4)
  end

  test "a player no longer on the map is 0x302", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {:ok, _player} = Zone.MapInstance.leave(map, p.handle)
    assert {%{sent: [%ItemDropAck{error: 0x302}]}, _log} = drop(state, 9, 4)
  end

  # -- the answers to the menus

  test "drop with OK: 0x3001, the dropper's 0x1C0A with bit 8, 0x301; the row is gone with item_dropped",
       %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {x, y} = position(map, p.handle)
    {%{state: opened}, _log} = drop(state, 9, 4)

    {%{sent: sent, state: done, closed?: false}, ""} = answer(opened, 0)

    assert sent == [
             emptied(4),
             %BriefinfoDropeditemCmd{handle: 10_500, item_id: 0, x: x, y: y, drop_mob_handle: p.handle, attr: 8},
             ack(0x301)
           ]

    assert %ItemCellchangeCmd{exchange: 0x2404, location: 0x2404, item: <<0xFF, 0xFF>>} = hd(sent)
    assert done.menu == :none
    assert {:error, :empty} = Zone.Items.fetch(done.items, 9, 4)
    assert {:ok, %{instances: []}} = stored(p)
    assert log_types(p) == ["item_dropped"]
    assert %{10_500 => %Zone.GroundItem{dropper: dropper}} = :sys.get_state(map).ground_items
    assert dropper == p.handle
  end

  test "Cancel and any other reply: 0x3025 {0x1829}, nothing else", t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {%{state: opened}, _log} = drop(state, 9, 4)

    for reply <- [1, 2, 255] do
      assert {%{sent: [%ItemBreakfailCmd{error: 0x1829}], state: %{menu: :none}}, ""} = answer(opened, reply)
    end

    assert {:ok, %{instances: [_]}} = stored(p)
    assert log_types(p) == []
  end

  test "a full pool: 0x304 with a warning line, the row put back with every column", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {:ok, before} = stored(p)
    {%{state: opened}, _log} = drop(state, 9, 4)
    {:ok, boots} = Zone.Items.fetch(state.items, 9, 4)

    taken = %Zone.GroundItem{
      handle: 10_500,
      x: 100,
      y: 100,
      dimension: 0,
      dropper: 8000,
      instance: boots,
      right: :all,
      right_until: 0,
      vanish_at: Clock.monotonic_time(:millisecond) + 3_600_000
    }

    full = Map.new(10_500..13_499, &{&1, %{taken | handle: &1}})
    :sys.replace_state(map, &%{&1 | ground_items: full})

    try do
      {%{sent: sent, state: done}, log} = answer(opened, 0)
      assert sent == [ack(0x304)]

      assert log =~
               "[warning] Zone: item drop refused: character #{p.character_id}, map RouN: no free ground item handle, peer flow-test"

      assert done.items == state.items
      assert stored(p) == {:ok, before}
      assert log_types(p) == ["item_dropped", "item_drop_returned"]
    after
      :sys.replace_state(map, &%{&1 | ground_items: %{}})
    end
  end

  test "no spot: 0x305 with a debug line, the row put back", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {:ok, before} = stored(p)
    {%{state: opened}, _log} = drop(state, 9, 4)

    :sys.replace_state(map, fn s ->
      %{s | block_data: %{s.block_data | bits: :binary.copy(<<0xFF>>, byte_size(s.block_data.bits))}}
    end)

    {%{sent: [%ItemDropAck{error: 0x305}], state: done}, log} = answer(opened, 0)
    assert log =~ "[debug] Zone: item drop refused: character #{p.character_id}, map RouN: no free spot, peer flow-test"
    assert done.items == state.items
    assert stored(p) == {:ok, before}
    assert log_types(p) == ["item_dropped", "item_drop_returned"]
  end

  test "destroy: two confirmations, then 0x3001 and 0x3024; the row is gone with item_destroyed", %{map: map} = t do
    {p, state} = in_world!(t, [{1, @kit, 3}])
    at = position(map, p.handle)
    {:ok, kit} = Zone.Items.fetch(state.items, 9, 1)
    {%{state: first}, _log} = drop(state, 9, 1, 3)

    {%{sent: [second_menu], state: second}, ""} = answer(first, 0)
    assert second_menu == Zone.Drop.menu(:destroy_second, at)
    assert second_menu.title == "Do you want to destory the selected item?"
    assert second.menu == {:item, :destroy_second, kit, at}
    assert {:ok, %{instances: [_]}} = stored(p)

    {%{sent: [emptied, %ItemBreaksuccessCmd{}], state: done}, ""} = answer(second, 0)
    assert emptied == emptied(1)
    assert done.menu == :none
    assert {:error, :empty} = Zone.Items.fetch(done.items, 9, 1)
    assert {:ok, %{instances: []}} = stored(p)
    assert log_types(p) == ["item_destroyed"]
    assert :sys.get_state(map).ground_items == %{}
  end

  test "Cancel of either destroy menu: 0x3025 {0x1829}", t do
    {p, state} = in_world!(t, [{1, @kit, 3}])
    {%{state: first}, _log} = drop(state, 9, 1, 3)
    assert {%{sent: [%ItemBreakfailCmd{error: 0x1829}]}, _log} = answer(first, 1)
    {%{state: second}, _log} = answer(first, 0)
    assert {%{sent: [%ItemBreakfailCmd{error: 0x1829}], state: %{menu: :none}}, _log} = answer(second, 1)
    assert {:ok, %{instances: [_]}} = stored(p)
  end

  test "an OK for a cell that changed is answered like Cancel with a debug line", t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {%{state: opened}, _log} = drop(state, 9, 4)
    changed = %{opened | items: Zone.Items.delete(opened.items, 9, 4)}

    {%{sent: [%ItemBreakfailCmd{error: 0x1829}], state: %{menu: :none}}, log} = answer(changed, 0)
    assert log =~ "[debug] Zone: item menu answer dropped: the cell changed, peer flow-test"
    assert {:ok, %{instances: [_]}} = stored(p)
  end

  test "an OK from farther than 1000 units is answered like Cancel with a debug line", t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {%{state: %{menu: {:item, :drop, boots, {x, y}}} = opened}, _log} = drop(state, 9, 4)
    # the menu opened elsewhere: the player stands 1001, then 1000 units from it
    from = fn dx -> %{opened | menu: {:item, :drop, boots, {x - dx, y}}} end

    {%{sent: [%ItemBreakfailCmd{error: 0x1829}]}, log} = answer(from.(1001), 0)
    assert log =~ "[debug] Zone: item menu answer dropped: too far from where the menu opened, peer flow-test"
    assert {:ok, %{instances: [_]}} = stored(p)

    assert {%{sent: [_emptied, %BriefinfoDropeditemCmd{}, %ItemDropAck{error: 0x301}]}, ""} = answer(from.(1000), 0)
  end

  test "an OK from a player no longer on the map is answered like Cancel with a debug line", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {%{state: opened}, _log} = drop(state, 9, 4)
    {:ok, _player} = Zone.MapInstance.leave(map, p.handle)

    {%{sent: [%ItemBreakfailCmd{error: 0x1829}]}, log} = answer(opened, 0)
    assert log =~ "[debug] Zone: item menu answer dropped: not on the map, peer flow-test"
  end

  test "a stored row that differs closes the connection with one error line", t do
    {p, state} = in_world!(t, [{4, @boots, 1}, {1, @kit, 3}])
    {%{state: opened}, _log} = drop(state, 9, 4)
    {:ok, boots} = Zone.Items.fetch(state.items, 9, 4)
    owner = state.items.owner
    :ok = Persistence.destroy_item(owner, Zone.Items.stored(boots), "RouN")

    {%{sent: [], closed?: true}, log} = answer(opened, 0)

    assert [_] =
             Regex.scan(
               ~r/\[error\] Zone: connection closed: item drop failed: character #{p.character_id}, item key #{boots.key}: the stored item differs, peer flow-test/,
               log
             )

    {%{state: first}, _log} = drop(state, 9, 1, 3)
    {%{state: second}, _log} = answer(first, 0)
    {:ok, kit} = Zone.Items.fetch(state.items, 9, 1)
    :ok = Persistence.destroy_item(owner, Zone.Items.stored(kit), "RouN")
    {%{sent: [], closed?: true}, log} = answer(second, 0)

    assert log =~
             "[error] Zone: connection closed: item destroy failed: character #{p.character_id}, item key #{kit.key}: the stored item differs"
  end

  test "result/2: a failed put-back closes with one error line" do
    state = %Zone.Handler{checksums: []}

    assert {^state, [{:close, :error, "item drop failed: character 7, item key 9: not put back: database failure"}]} =
             Zone.Drop.result(state, {:failed, :put_back, 7, 9, :database})

    assert {^state, [{:close, :error, "item drop failed: character 7, item key 9: database failure"}]} =
             Zone.Drop.result(state, {:failed, :drop, 7, 9, :database})

    assert {^state,
            [{:log, :debug, "item drop refused: character 7: not on the map"}, {:send, %ItemDropAck{error: 0x305}}]} =
             Zone.Drop.result(state, {:not_dropped, :not_on_map, 7, "RouN"})
  end
end
