defmodule Zone.PickUpTest do
  # The pick-up flow (Zone.PickUp) called directly: the test process is the connection, a map instance RouN of world
  # 200 with the real block data, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a
  # flow"). Ground items are put on the ground through the map instance, as Zone.Drop does after its menu.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemPickAck
  alias Proto.Packets.ItemPickReq
  alias Proto.Packets.ItemSomeonepickCmd
  alias Proto.Packets.MapLogoutCmd

  @moduletag capture_log: true

  # RouN, where the captured drop happened (CanItem 1)
  @spot {7238, 8952}
  @far_spot {7400, 8952}
  @times %{looting: 20_000, vanish: 60_000}

  # item IDs (original-data): LeatherBoots, BestLowHpPotion (MaxLot 50), KQ_Ice01 (MaxLot 1, KQItem limit 1)
  @boots 0
  @potion 3500
  @ice 57_001

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("pick", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character with its inventory items (`{slot, item_id, lot}`, box 9) at the point, entered and in the world.
  defp in_world!(%{uid: uid}, items, who \\ {"Pick1", 0}, point \\ @spot) do
    {name, slot} = who
    {x, y} = point
    c = Factory.character(uid, %{world_id: 200, slot: slot, name: name, login_map: "RouN", login_x: x, login_y: y})

    for {slot, item_id, lot} <- items,
        do:
          Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: name,
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self(), items: items}}
  end

  # The item of the cell on the ground, as the drop flow does it after its menu: its row is deleted, the map instance
  # creates the ground item, the cell is empty. Returns the state and the object handle.
  defp ground!(map, p, state, slot, right \\ nil) do
    {:ok, instance} = Zone.Items.fetch(state.items, 9, slot)
    :ok = Persistence.drop_item(state.items.owner, Zone.Items.stored(instance), "RouN")
    assert {:ok, _} = Zone.Presence.drop(p, instance, @times)
    [handle] = Map.keys(:sys.get_state(map).ground_items) |> Enum.sort() |> Enum.take(-1)
    if right, do: all!(map, handle)
    {%{state | items: Zone.Items.delete(state.items, 9, slot)}, handle, instance}
  end

  defp all!(map, handle),
    do:
      :sys.replace_state(
        map,
        &%{&1 | ground_items: Map.update!(&1.ground_items, handle, fn i -> %{i | right: :all} end)}
      )

  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp pick(state, handle), do: run(fn -> Zone.PickUp.packet(state, %ItemPickReq{handle: handle}) end)

  defp stored(p), do: Persistence.load_items(200, account_of(p.character_id), p.character_id)

  defp account_of(character_id) do
    [[uid]] = Persistence.Repo.active().query!("SELECT account_id FROM characters WHERE id = #{character_id}").rows
    uid
  end

  defp log_types(p) do
    sql = "SELECT type FROM game_log WHERE character_id = #{p.character_id} AND type LIKE 'item_%' ORDER BY id"
    for [type] <- Persistence.Repo.active().query!(sql).rows, do: type
  end

  defp picked_rows do
    Persistence.Repo.active().all(from(g in Persistence.GameLog, where: g.type == "item_picked_up", order_by: g.id))
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  defp refusal(code, handle), do: %ItemPickAck{item_id: 0xFFFF, lot: 0, error: code, handle: handle}

  # every inventory cell but the free ones holds a copy of the instance (the item state only: no row)
  defp fill(state, %Zone.Items.Instance{} = copy, free) do
    cells = for s <- 0..47, s not in free, into: state.items.cells, do: {{9, s}, %{copy | slot: s, key: 90_000 + s}}
    %{state | items: %{state.items | cells: cells}}
  end

  # a refusal changes nothing: one sent packet with the debug line, the item state, the rows and the log as before
  defp refused(fun, state, p, code, shown, text) do
    before = {stored(p), log_types(p)}
    {run, log} = fun.()
    assert run.sent == [refusal(code, shown)]
    assert run.state == state
    refute run.closed?

    assert log =~
             "[debug] Zone: item pick-up refused (0x#{Integer.to_string(code, 16)}): character #{p.character_id}: #{text}, peer flow-test"

    assert {stored(p), log_types(p)} == before
    assert picked_rows() == []
  end

  @elsewhere "another dimension or not a ground item"

  # -- the refusals, in the order of the checks

  test "check 1: an unknown handle is 0x34B with the requested handle", t do
    {p, state} = in_world!(t, [])
    refused(fn -> pick(state, 13_499) end, state, p, 0x34B, 13_499, "no such ground item")
  end

  test "check 2: the handle of a player or an NPC is 0x343", %{map: map} = t do
    {p, state} = in_world!(t, [])
    refused(fn -> pick(state, p.handle) end, state, p, 0x343, 0xFFFF, @elsewhere)
    npc = :sys.get_state(map).npc_index |> Map.keys() |> List.first()
    assert is_integer(npc)
    refused(fn -> pick(state, npc) end, state, p, 0x343, 0xFFFF, @elsewhere)
  end

  test "check 2: another dimension is 0x343, although the picker is the dropper standing on the item",
       %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {state, handle, _instance} = ground!(map, p, state, 4)
    :ok = Zone.MapInstance.set_layer(map, p.handle, 1, 0)
    refused(fn -> pick(state, handle) end, state, p, 0x343, 0xFFFF, @elsewhere)
    assert Map.has_key?(:sys.get_state(map).ground_items, handle)
  end

  test "check 3: farther than 125 units is 0x344", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {_state, handle, _instance} = ground!(map, p, state, 4, :all)
    {q, far} = in_world!(t, [], {"Pick2", 1}, @far_spot)
    refused(fn -> pick(far, handle) end, far, q, 0x344, 0xFFFF, "farther than 125 units")
    assert Map.has_key?(:sys.get_state(map).ground_items, handle)
  end

  test "check 4: another character before the right ends is 0x345", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {_state, handle, _instance} = ground!(map, p, state, 4)
    {q, other} = in_world!(t, [], {"Pick2", 1})
    refused(fn -> pick(other, handle) end, other, q, 0x345, 0xFFFF, "no pick-up right")
    assert Map.has_key?(:sys.get_state(map).ground_items, handle)
  end

  test "check 5: the pick-up limit of a KQ item is 0x34A; without one in the inventory it succeeds", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @ice, 1}, {5, @ice, 1}])
    {state, handle, _instance} = ground!(map, p, state, 5)
    refused(fn -> pick(state, handle) end, state, p, 0x34A, 0xFFFF, "over the pick-up limit of the item")
    assert Map.has_key?(:sys.get_state(map).ground_items, handle)

    state = %{state | items: Zone.Items.delete(state.items, 9, 4)}
    assert {%{sent: [_, %ItemPickAck{item_id: @ice, lot: 1, error: 0x341}, _]}, ""} = pick(state, handle)
  end

  test "check 6: a full inventory is 0x346", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {:ok, boots} = Zone.Items.fetch(state.items, 9, 4)
    {state, handle, _instance} = ground!(map, p, state, 4)
    state = fill(state, boots, [])
    refused(fn -> pick(state, handle) end, state, p, 0x346, 0xFFFF, "inventory full")
    assert Map.has_key?(:sys.get_state(map).ground_items, handle)
  end

  test "check 6: with 48 occupied cells a potion still merges into a stack with room", %{map: map} = t do
    {p, state} = in_world!(t, [{0, @potion, 10}, {1, @potion, 3}, {2, @boots, 1}])
    {:ok, boots} = Zone.Items.fetch(state.items, 9, 2)
    {state, handle, _instance} = ground!(map, p, state, 1)
    state = fill(state, boots, [0, 2])
    assert {%{sent: [_, %ItemPickAck{error: 0x341, lot: 3}, _], closed?: false}, ""} = pick(state, handle)
  end

  test "not on the map: 0x342 with a debug line", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {state, handle, _instance} = ground!(map, p, state, 4)
    {:ok, _player} = Zone.MapInstance.leave(map, p.handle)
    refused(fn -> pick(state, handle) end, state, p, 0x342, 0xFFFF, "not on the map")
    assert Map.has_key?(:sys.get_state(map).ground_items, handle)
  end

  # -- the pick-up

  test "an empty cell: 0x3001, 0x300A, 0x1805; the row is back under its key with item_picked_up", %{map: map} = t do
    {p, state} = in_world!(t, [{0, @boots, 1}, {2, @boots, 1}, {4, @boots, 1}])
    {state, handle, boots} = ground!(map, p, state, 4, :all)
    {:ok, %{instances: before}} = stored(p)
    flush()

    {%{sent: sent, state: done, closed?: false}, ""} = pick(state, handle)
    new = %{boots | box: 9, slot: 1}

    assert sent == [
             Zone.Items.cell_change({9, 1}, {9, 1}, new),
             %ItemPickAck{item_id: 0, lot: 1, error: 0x341, handle: 0xFFFF},
             %MapLogoutCmd{handle: handle}
           ]

    assert Zone.Items.fetch(done.items, 9, 1) == {:ok, new}
    assert :sys.get_state(map).ground_items == %{}

    {:ok, %{instances: after_pick}} = stored(p)
    assert [row] = after_pick -- before
    assert %{key: key, box: 9, slot: 1, item_id: 0, lot: 1} = row
    assert key == boots.key
    assert row.upgrade == boots.upgrade
    assert row.attributes == Zone.Items.stored(boots).attributes
    assert log_types(p) == ["item_dropped", "item_picked_up"]

    assert [%{item_key: ^key, item_id: 0, count: 1, map: "RouN", details: %{"box" => 9, "slot" => 1}}] = picked_rows()
  end

  test "a stack: the lot goes onto the first stack that holds it; 0x3001 shows the grown stack", %{map: map} = t do
    {p, state} = in_world!(t, [{0, @potion, 10}, {4, @potion, 3}])
    {state, handle, picked} = ground!(map, p, state, 4, :all)
    {:ok, %{instances: [%{key: stack}]}} = stored(p)

    {%{sent: sent, state: done}, ""} = pick(state, handle)
    {:ok, grown} = Zone.Items.fetch(done.items, 9, 0)
    assert grown.lot == 13

    assert [cell, %ItemPickAck{item_id: 3500, lot: 3, error: 0x341, handle: 0xFFFF}, %MapLogoutCmd{}] = sent
    assert cell == Zone.Items.cell_change({9, 0}, {9, 0}, grown)
    assert ItemCellchangeCmd.encode(cell) == Base.decode16!("00240024ac0d0d", case: :lower)

    assert {:ok, %{instances: [%{key: ^stack, lot: 13}]}} = stored(p)
    assert [%{item_key: key, count: 3, details: details}] = picked_rows()
    assert key == picked.key
    assert details == %{"into_key" => stack, "box" => 9, "slot" => 0, "lot_after" => 13}
  end

  test "never spread: a stack that holds the lot, else a new cell", %{map: map} = t do
    {p, state} = in_world!(t, [{0, @potion, 48}, {1, @potion, 45}, {2, @potion, 4}, {3, @potion, 6}])
    {state, small, _} = ground!(map, p, state, 2, :all)
    {state, big, picked} = ground!(map, p, state, 3, :all)

    {%{state: state}, ""} = pick(state, small)
    assert {:ok, %{lot: 49}} = Zone.Items.fetch(state.items, 9, 1)
    assert {:ok, %{lot: 48}} = Zone.Items.fetch(state.items, 9, 0)

    {%{state: state}, ""} = pick(state, big)
    assert {:ok, %{lot: 49}} = Zone.Items.fetch(state.items, 9, 1)
    assert {:ok, %{lot: 48}} = Zone.Items.fetch(state.items, 9, 0)
    assert {:ok, %{lot: 6, key: key}} = Zone.Items.fetch(state.items, 9, 2)
    assert key == picked.key

    assert {:ok, %{instances: rows}} = stored(p)
    assert Enum.map(rows, &{&1.slot, &1.lot}) == [{0, 48}, {1, 49}, {2, 6}]
  end

  test "a race: the first pick-up wins, the second is 0x34B; one row, one log row", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {state, handle, _boots} = ground!(map, p, state, 4, :all)
    {q, other} = in_world!(t, [], {"Pick2", 1})

    assert {%{sent: [_, %ItemPickAck{error: 0x341}, _]}, ""} = pick(state, handle)
    {run, log} = pick(other, handle)
    assert run.sent == [refusal(0x34B, handle)]
    assert log =~ "[debug] Zone: item pick-up refused (0x34B): character #{q.character_id}: no such ground item"
    assert {:ok, %{instances: [_]}} = stored(p)
    assert {:ok, %{instances: []}} = stored(q)
    assert [_] = picked_rows()
  end

  test "a failed insert closes with one error line; the item is not put back", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {state, handle, boots} = ground!(map, p, state, 4, :all)
    # the first empty cell is taken in the database only
    Factory.item_instance(%{owner: {:character, p.character_id}, box: 9, slot: 0, item_id: @boots, lot: 1, attr: nil})

    {%{sent: [], closed?: true, state: after_pick}, log} = pick(state, handle)

    assert [_] =
             Regex.scan(
               ~r/\[error\] Zone: connection closed: item pick-up failed: character #{p.character_id}, item key #{boots.key}: the stored item differs, peer flow-test/,
               log
             )

    assert :sys.get_state(map).ground_items == %{}
    assert after_pick.items == state.items
    assert picked_rows() == []
  end

  test "the other viewers get 0x3014 and 0x1805 in one delivery", %{map: map} = t do
    {p, state} = in_world!(t, [{4, @boots, 1}])
    {state, handle, _boots} = ground!(map, p, state, 4, :all)
    {_q, _other} = in_world!(t, [], {"Pick2", 1})
    flush()

    {%{sent: [_, _, %MapLogoutCmd{handle: ^handle}]}, ""} = pick(state, handle)

    assert_received {:cluster,
                     {:packets,
                      [%ItemSomeonepickCmd{picker: "Pick1", item_id: 0, lot: 1}, %MapLogoutCmd{handle: ^handle}]}}
  end

  test "result/2 of hand-built results" do
    state = %Zone.Handler{checksums: []}

    assert {^state, [{:close, :error, "item pick-up failed: character 7, item key 9: database failure"}]} =
             Zone.PickUp.result(state, {:failed, 7, 9, :database})

    assert {^state,
            [
              {:log, :debug, "item pick-up refused (0x34B): character 7: no such ground item"},
              {:send, %ItemPickAck{item_id: 0xFFFF, lot: 0, error: 0x34B, handle: 10_500}}
            ]} = Zone.PickUp.result(state, {:refused, :unknown, 7, 10_500})

    assert {^state, [_, {:send, %ItemPickAck{error: 0x344, handle: 0xFFFF}}]} =
             Zone.PickUp.result(state, {:refused, :too_far, 7, 10_500})
  end
end
