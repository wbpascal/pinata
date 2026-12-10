defmodule Zone.PresenceTest do
  # Zone.Presence against a map instance and the database; the test process is the connection. No sockets.
  use ExUnit.Case, async: false
  import TestDriver, only: [wait_until: 1]
  import Ecto.Query

  alias Proto.Packets.ActMovefailAck
  alias Proto.Packets.ActSomeoneemoticonCmd

  @moduletag :tmp_dir
  @moduletag capture_log: true

  defp dir, do: System.fetch_env!("PINATA_TEST_DATA_DIR")

  # A copy of the map's block data with every cell free, so that players can enter at any point; one per run and map.
  defp free_dir(name) do
    free = Path.join(System.tmp_dir!(), "pinata-free-blocks-#{System.pid()}")
    path = Path.join([free, "BlockInfo", name <> ".shbd"])

    if not File.exists?(path) do
      {:ok, <<bpr::little-32, rows::little-32>> = head} =
        File.open(Path.join([dir(), "BlockInfo", name <> ".shbd"]), [:read, :binary], &IO.binread(&1, 8))

      File.mkdir_p!(Path.dirname(path))
      File.write!(path, head <> :binary.copy(<<0>>, bpr * rows))
    end

    free
  end

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, uid} = Persistence.create_account("presence", "pw")

    c =
      Factory.character(uid, %{
        world_id: 200,
        name: "Presence1",
        login_map: "Rou",
        login_x: 1000,
        login_y: 1000,
        hp: 52,
        sp: 10
      })

    map = start_supervised!({Zone.MapInstance, {200, "Rou", free_dir("Rou")}}, id: "Rou")

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Presence1",
      map: "Rou"
    }

    %{cid: c.id, map: map, entry: entry}
  end

  defp row(cid), do: Persistence.Repo.active().get!(Persistence.Character, cid)
  defp delete_row(cid), do: Persistence.Repo.active().query!("DELETE FROM characters WHERE id = #{cid}")

  defp enter!(entry) do
    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{}} = Zone.Presence.enter(entry, "127.0.0.1", self())
    p
  end

  defp target, do: start_supervised!({Zone.MapInstance, {200, "RouVal01", free_dir("RouVal01")}}, id: "RouVal01")

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  defp on_map(map, handle), do: Map.fetch(:sys.get_state(map).players, handle)

  test "enter: the presence holds what the connection keeps", %{map: map, cid: cid, entry: entry} do
    assert {:ok, %Zone.Presence{} = p, %Zone.Player{handle: h}, %Zone.Items{}} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {p.handle, p.map, p.character_id, p.name, p.admin_level} == {h, map, cid, "Presence1", 0}
    assert {:ok, %Zone.Player{handle: ^h}} = Zone.Presence.current(p)
  end

  test "enter: a first entry returns the item state, the player wears the look of box 8", %{cid: cid, entry: entry} do
    Persistence.Repo.active().query!("UPDATE characters SET money = 4321 WHERE id = #{cid}")
    Factory.item(cid, 12, 1250, 2)
    Factory.item_instance(%{owner: {:character, cid}, box: 9, slot: 3, item_id: 3203, lot: 50, attr: nil})

    assert {:ok, %Zone.Presence{}, %Zone.Player{} = player, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert items.cen == 4321
    assert items.owner == %{world_id: 200, account_id: entry.user_no, character_id: cid}
    assert [%Zone.Items.Instance{item_id: 3203, lot: 50, slot: 3}] = Zone.Items.instances(items, 9)
    assert [%Zone.Items.Instance{item_id: 1250, slot: 12}] = Zone.Items.instances(items, 8)
    assert Persistence.Equipment.worn(player.equipment) == [%{slot: 12, item_id: 1250, upgrade: 2}]
  end

  test "enter: a map change reads the look and the cen from the database", %{cid: cid, entry: entry} do
    target()
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    assert {:ok, parked} = Zone.Presence.depart(p, live)
    assert Persistence.Equipment.worn(parked.equipment) == []

    Persistence.Repo.active().query!("UPDATE characters SET money = 777 WHERE id = #{cid}")
    Factory.item(cid, 10, 1250, 1)

    change = %{entry | kind: :map_change, map: "RouVal01", x: 1000, y: 1000, player: parked}

    assert {:ok, %Zone.Presence{}, %Zone.Player{} = player, %Zone.Items{cen: 777} = items} =
             Zone.Presence.enter(change, "127.0.0.1", self())

    assert Persistence.Equipment.worn(player.equipment) == [%{slot: 10, item_id: 1250, upgrade: 1}]
    assert [%Zone.Items.Instance{item_id: 1250, slot: 10}] = Zone.Items.instances(items, 8)
  end

  test "leave: removed, saved with the play minutes", %{map: map, cid: cid, entry: entry} do
    Application.put_env(:pinata, :clock_source, TestClock)

    on_exit(fn ->
      Application.delete_env(:pinata, :clock_source)
      TestClock.reset()
    end)

    TestClock.set(1_000_000_000)
    p = enter!(entry)
    move(map, p.handle, 1200, 1300)
    TestClock.set(1_125_000_000)

    assert {:ok, %Zone.Player{x: 1200, y: 1300}} = Zone.Presence.leave(p)
    r = row(cid)
    assert {r.login_x, r.login_y, r.play_minutes} == {1200, 1300, 2}
    assert r.logout_at != nil
    assert {:error, :not_on_map} = Zone.Presence.current(p)
    assert {:error, :not_on_map} = Zone.Presence.leave(p)
  end

  test "equip/3 sets the look, and is :not_on_map after a leave", %{map: map, entry: entry} do
    p = enter!(entry)
    {:ok, _} = Zone.Presence.login_complete(p)
    look = Persistence.Equipment.new([%{slot: 12, item_id: 250, upgrade: 0}])

    assert :ok = Zone.Presence.equip(p, look, [{12, %{item_id: 250, upgrade: 0}}])
    assert {:ok, %Zone.Player{equipment: ^look}} = Zone.Presence.current(p)
    assert %Zone.Player{equipment: ^look} = :sys.get_state(map).players[p.handle]

    assert {:ok, _} = Zone.Presence.leave(p)
    assert {:error, :not_on_map} = Zone.Presence.equip(p, look, [])
  end

  test "leave with a failing save: the player is off the map all the same", %{map: map, cid: cid, entry: entry} do
    p = enter!(entry)
    delete_row(cid)
    assert {:error, {:save, :not_found}} = Zone.Presence.leave(p)
    assert :error = on_map(map, p.handle)
  end

  test "auto-save: the live player is saved and stays", %{map: map, cid: cid, entry: entry} do
    p = enter!(entry)
    move(map, p.handle, 1100, 1200)
    assert :ok = Zone.Presence.auto_save(p)
    r = row(cid)
    assert {r.login_x, r.login_y, r.logout_at} == {1100, 1200, nil}

    delete_row(cid)
    assert {:error, {:save, :not_found}} = Zone.Presence.auto_save(p)
    assert {:ok, _} = on_map(map, p.handle)
  end

  test "a refused map change: the player is still on the map", %{map: map, cid: cid, entry: entry} do
    target = target()
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    delete_row(cid)

    assert {:error, {:save, :not_found}} = Zone.Presence.depart(p, live)
    assert {:ok, %{x: 1000, y: 1000}} = on_map(map, p.handle)

    assert {:error, {:save, :not_found}} = Zone.Presence.relocate(p, live, {1100, 1100})
    assert {:ok, %{x: 1000, y: 1000}} = on_map(map, p.handle)

    assert {:error, {:save, :not_found}} = Zone.Presence.hand_over(p, live, "RouVal01", {1000, 1000})
    assert {:ok, %{x: 1000, y: 1000}} = on_map(map, p.handle)
    assert :sys.get_state(target).players == %{}
  end

  test "relocate: saved, then moved inside the instance", %{cid: cid, entry: entry} do
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    assert {:ok, %Zone.Player{x: 1100, y: 1100, mode: 0}} = Zone.Presence.relocate(p, live, {1100, 1100})
    assert row(cid).logout_at == nil
  end

  test "depart: saved with the logout time, then removed", %{cid: cid, entry: entry} do
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    h = p.handle
    assert {:ok, %Zone.Player{handle: ^h}} = Zone.Presence.depart(p, live)
    assert row(cid).logout_at != nil
    assert {:error, :not_on_map} = Zone.Presence.current(p)
  end

  test "hand_over: the player moves to the target under its handle", %{map: map, cid: cid, entry: entry} do
    target = target()
    p = enter!(entry)
    h = p.handle
    {:ok, live} = Zone.Presence.current(p)

    assert {:ok, %Zone.Presence{map: ^target, handle: ^h}, %Zone.Player{map: "RouVal01", handle: ^h}} =
             Zone.Presence.hand_over(p, live, "RouVal01", {1000, 1000})

    assert {:ok, _} = on_map(target, h)
    assert :error = on_map(map, h)
    assert row(cid).logout_at == nil
  end

  test "hand_over to a target that cannot take the player is :unavailable", %{map: map, entry: entry} do
    target = target()
    p = enter!(entry)
    h = p.handle
    {:ok, live} = Zone.Presence.current(p)

    # a stub player under the same handle on the target
    stub = %{live | conn: :none, map: "RouVal01"}
    {:ok, _} = Zone.MapInstance.enter(target, stub, h)

    assert {:error, :unavailable} = Zone.Presence.hand_over(p, live, "RouVal01", {1000, 1000})
    assert {:ok, _} = on_map(map, h)

    assert {:error, :unavailable} = Zone.Presence.hand_over(p, live, "RouN", {1000, 1000})
    assert {:ok, _} = on_map(map, h)
  end

  test "the two delivery modes", %{entry: entry} do
    p = enter!(entry)
    assert {:ok, [_ | _]} = Zone.Presence.login_complete(p)
    {:ok, %{x: x, y: y}} = Zone.Presence.current(p)
    pt = {x, y}

    assert {:ok, [%ActMovefailAck{}]} = Zone.Presence.move(p, :walk, pt, pt)
    refute_received {:cluster, {:packets, _}}
    assert {:ok, [%ActSomeoneemoticonCmd{}]} = Zone.Presence.action(p, {:emote, 7})
    refute_received {:cluster, {:packets, _}}
    assert {:ok, list} = Zone.Presence.stop(p, pt)
    assert is_list(list)
    assert {:ok, chat} = Zone.Presence.chat(p, :normal, %{item_link_count: 0, content: "hi", links: ""})
    assert is_list(chat)
    assert {:ok, informed} = Zone.Presence.inform(p, p.handle)
    assert is_list(informed)
    assert {:error, :no_npc} = Zone.Presence.npc(p, 0)
    assert {:ok, false} = Zone.Presence.near_npc(p, "no such mob")
    assert {:ok, {_, _}} = Zone.Presence.free_spot(p)
    assert {:error, :not_entered} = Zone.Presence.login_complete(p)
  end

  test "a dead map instance: every operation is :map_lost", %{map: map, cid: cid, entry: entry} do
    p = enter!(entry)
    {:ok, _} = Zone.Presence.login_complete(p)
    {:ok, live} = Zone.Presence.current(p)
    target = target()
    pt = {live.x, live.y}

    ref = Process.monitor(map)
    Process.exit(map, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}

    line = %{item_link_count: 0, content: "hi", links: ""}

    for {name, call} <- [
          current: fn -> Zone.Presence.current(p) end,
          login_complete: fn -> Zone.Presence.login_complete(p) end,
          inform: fn -> Zone.Presence.inform(p, p.handle) end,
          chat: fn -> Zone.Presence.chat(p, :normal, line) end,
          move: fn -> Zone.Presence.move(p, :walk, pt, pt) end,
          stop: fn -> Zone.Presence.stop(p, pt) end,
          action: fn -> Zone.Presence.action(p, :jump) end,
          equip: fn -> Zone.Presence.equip(p, Persistence.Equipment.new([]), []) end,
          npc: fn -> Zone.Presence.npc(p, 0) end,
          near_npc: fn -> Zone.Presence.near_npc(p, "Gate_Town") end,
          free_spot: fn -> Zone.Presence.free_spot(p) end,
          auto_save: fn -> Zone.Presence.auto_save(p) end,
          leave: fn -> Zone.Presence.leave(p) end,
          relocate: fn -> Zone.Presence.relocate(p, live, pt) end,
          depart: fn -> Zone.Presence.depart(p, live) end,
          hand_over: fn -> Zone.Presence.hand_over(p, live, "RouVal01", pt) end
        ] do
      assert {name, {:error, :map_lost}} == {name, call.()}
    end

    assert :sys.get_state(target).players == %{}

    assert {:ok, ^live} = Zone.Presence.leave_stopped(p, live)
    assert row(cid).logout_at != nil
  end

  # A map instance that is alive but does not answer: suspended, never killed; calls wait :map_call_ms.
  defp silent!(map, ms) do
    Application.put_env(:pinata, :map_call_ms, ms)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)
  end

  test "a map instance that does not answer in time: every operation is :map_timeout", %{map: map, entry: entry} do
    p = enter!(entry)
    {:ok, _} = Zone.Presence.login_complete(p)
    {:ok, live} = Zone.Presence.current(p)
    pt = {live.x, live.y}
    silent!(map, 50)

    line = %{item_link_count: 0, content: "hi", links: ""}

    for {name, call} <- [
          current: fn -> Zone.Presence.current(p) end,
          login_complete: fn -> Zone.Presence.login_complete(p) end,
          inform: fn -> Zone.Presence.inform(p, p.handle) end,
          chat: fn -> Zone.Presence.chat(p, :normal, line) end,
          move: fn -> Zone.Presence.move(p, :walk, pt, pt) end,
          stop: fn -> Zone.Presence.stop(p, pt) end,
          action: fn -> Zone.Presence.action(p, :jump) end,
          equip: fn -> Zone.Presence.equip(p, Persistence.Equipment.new([]), []) end,
          npc: fn -> Zone.Presence.npc(p, 0) end,
          near_npc: fn -> Zone.Presence.near_npc(p, "Gate_Town") end,
          free_spot: fn -> Zone.Presence.free_spot(p) end,
          auto_save: fn -> Zone.Presence.auto_save(p) end,
          leave: fn -> Zone.Presence.leave(p) end,
          relocate: fn -> Zone.Presence.relocate(p, live, pt) end
        ] do
      assert {name, {:error, :map_timeout}} == {name, call.()}
    end

    # the queued leave runs once the map instance answers again
    :ok = :sys.resume(map)
    wait_until(fn -> :sys.get_state(map).players == %{} end)
  end

  test "hand_over to a target that does not answer: :unavailable, the late player is discarded", %{
    map: map,
    entry: entry
  } do
    target = target()
    p = enter!(entry)
    h = p.handle
    {:ok, live} = Zone.Presence.current(p)
    silent!(target, 50)

    assert {:error, :unavailable} = Zone.Presence.hand_over(p, live, "RouVal01", {1000, 1000})
    assert {:ok, _} = on_map(map, h)

    # the enter and the discard behind it run before the state is read
    :ok = :sys.resume(target)
    assert :sys.get_state(target).players == %{}
    assert {:ok, _} = on_map(map, h)
  end

  defp world_left(cid),
    do:
      Persistence.Repo.active().query!("SELECT type FROM game_log WHERE character_id = #{cid} AND type = 'world_left'").rows

  test "hand_over whose old instance does not answer: the target is empty, the connection saves the leave itself",
       %{map: map, cid: cid, entry: entry} do
    target = target()
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    # two play minutes
    p = %{p | entered_at: p.entered_at - 125_000}
    assert row(cid).logout_at == nil
    silent!(map, 50)

    assert {:error, {:removal_timeout, {:ok, %Zone.Player{map: "Rou"}}}} =
             Zone.Presence.hand_over(p, live, "RouVal01", {1000, 1000})

    assert :sys.get_state(target).players == %{}
    r = row(cid)
    assert r.play_minutes == 2
    assert r.logout_at != nil
    assert {r.login_map, r.login_x, r.login_y} == {"Rou", live.x, live.y}
    assert [_] = world_left(cid)

    # the queued removal runs once the map instance answers again; a later leave finds nothing to save
    :ok = :sys.resume(map)
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    assert {:error, :not_on_map} = Zone.Presence.leave(p)
    assert row(cid).play_minutes == 2
    assert [_] = world_left(cid)
  end

  test "depart whose removal the map instance does not answer: the leave is saved once",
       %{map: map, cid: cid, entry: entry} do
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    # two play minutes
    p = %{p | entered_at: p.entered_at - 125_000}
    assert row(cid).logout_at == nil
    silent!(map, 50)

    assert {:error, {:removal_timeout, {:ok, ^live}}} = Zone.Presence.depart(p, live)
    r = row(cid)
    # added once, by the save before the removal
    assert r.play_minutes == 2
    assert r.logout_at != nil
    assert [_] = world_left(cid)

    :ok = :sys.resume(map)
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    assert {:error, :not_on_map} = Zone.Presence.leave(p)
    assert row(cid).play_minutes == 2
    assert [_] = world_left(cid)
  end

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

  defp clear_log, do: Persistence.Repo.active().query!("DELETE FROM game_log")

  defp entered_lost(uid, cid, map, reason),
    do: [{"world_entered", uid, cid, map, nil}, {"world_lost", uid, cid, map, %{"reason" => reason}}]

  test "enter: a first entry that fails after the load ends the stay with world_lost", %{cid: cid, entry: entry} do
    clear_log()
    assert {:error, :no_map} = Zone.Presence.enter(%{entry | map: "RouVal01"}, "127.0.0.1", self())
    assert stay(cid) == entered_lost(entry.user_no, cid, "Rou", "entry_failed")
  end

  test "enter: a first entry whose character is gone writes no row", %{cid: cid, entry: entry} do
    clear_log()
    delete_row(cid)
    assert {:error, :not_found} = Zone.Presence.enter(entry, "127.0.0.1", self())
    assert stay(cid) == []
  end

  test "enter: a failed map change entry ends the stay with world_lost", %{cid: cid, entry: entry} do
    clear_log()
    p = enter!(entry)
    {:ok, live} = Zone.Presence.current(p)
    assert {:ok, parked} = Zone.Presence.depart(p, live)

    change = %{entry | kind: :map_change, map: "RouVal01", x: 1000, y: 1000, player: parked}
    assert {:error, :no_map} = Zone.Presence.enter(change, "127.0.0.1", self())
    assert stay(cid) == entered_lost(entry.user_no, cid, "Rou", "entry_failed")
  end

  test "leave on a dead map instance writes world_lost (map_lost)", %{map: map, cid: cid, entry: entry} do
    clear_log()
    p = enter!(entry)
    ref = Process.monitor(map)
    Process.exit(map, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}

    assert {:error, :map_lost} = Zone.Presence.leave(p)
    assert stay(cid) == entered_lost(entry.user_no, cid, "Rou", "map_lost")
  end

  test "leave on a map instance that does not answer writes world_lost (map_timeout)",
       %{map: map, cid: cid, entry: entry} do
    clear_log()
    p = enter!(entry)
    silent!(map, 300)

    assert {:error, :map_timeout} = Zone.Presence.leave(p)
    assert stay(cid) == entered_lost(entry.user_no, cid, "Rou", "map_timeout")

    :ok = :sys.resume(map)
    wait_until(fn -> :sys.get_state(map).players == %{} end)
  end

  test "leave of a player gone from the map writes world_lost (not_on_map)", %{map: map, cid: cid, entry: entry} do
    clear_log()
    p = enter!(entry)
    assert {:ok, _} = Zone.MapInstance.leave(map, p.handle)

    assert {:error, :not_on_map} = Zone.Presence.leave(p)
    assert stay(cid) == entered_lost(entry.user_no, cid, "Rou", "not_on_map")
  end

  test "lost/2 writes world_lost with the reason", %{cid: cid, entry: entry} do
    clear_log()
    p = enter!(entry)
    assert :ok = Zone.Presence.lost(p, :no_session)
    assert stay(cid) == entered_lost(entry.user_no, cid, "Rou", "no_session")
  end
end
