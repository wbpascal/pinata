defmodule ItemRemovalTest do
  # End-to-end over real sockets: the items the server removes without a request (Zone.Removal, flow:
  # docs/technical/flows/item-removal.md), with the test clock. Bytes from test/replay/transcripts:
  # 26_11_15_21c_expired-item (file line 185: the 0x3001 of the expired boots) and
  # 26_12_04_53_items-bound-storage-arrange-equip-briefs (file lines 130 and 131: the 0x3001 of the two KQ potions
  # at the map login). The 0x3002 of a worn piece: 26_11_15_idle_in_world, lines 165 and 166.
  use ExUnit.Case, async: false
  import Ecto.Query
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  alias Proto.Packets.ItemAttr

  @moduletag capture_log: true

  # the capture time of 21c: the end time of its boots (2020) has passed
  @t0 1_794_768_880_000_000

  @boots 0
  @kq_potion 3203
  @potion 3501
  @raina %{login_x: 5231, login_y: 7450}

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    :ok = TestSessions.empty_accounts()
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(@t0)

    on_exit(fn ->
      Application.delete_env(:pinata, :clock_source)
      TestClock.reset()
    end)

    %{map: map}
  end

  # -- helpers

  defp send!(client, body) do
    {:ok, client} = TestClient.send_raw(client, body)
    client
  end

  defp op(<<lo, hi, _::binary>>), do: hi * 256 + lo

  defp until!(client, opcode, acc \\ []) do
    assert {:ok, body, client} = TestClient.recv_raw(client)
    if op(body) == opcode, do: {Enum.reverse([body | acc]), client}, else: until!(client, opcode, [body | acc])
  end

  # the bodies the server sent before the answer of a heartbeat, NPC appears (0x1C08) and heartbeats left out
  defp bodies!(client) do
    client = send!(client, <<0x04, 0x08>>)
    {bodies, client} = until!(client, 0x0805)
    {bodies |> Enum.drop(-1) |> Enum.reject(&(op(&1) in [0x1C08, 0x0804])), client}
  end

  defp seed(owner, box, slot, item_id, lot, attr \\ nil),
    do: Factory.item_instance(%{owner: owner, box: box, slot: slot, item_id: item_id, lot: lot, attr: attr}, TestClock)

  defp boots_attr do
    {:ok, bytes} = ItemAttr.encode(%{ItemAttr.default(:boot) | end_time: ~N[2020-01-01 00:00:00]})
    bytes
  end

  # the character with its seeds, in the world
  defp player!(account, name, attrs, seeds) do
    c = TestDriver.account(account, name, attrs)
    seeds.(c)
    {c, in_world(endpoints(), account, name, [])}
  end

  defp game_log(character_id, type) do
    Persistence.Repo.active().all(
      from(g in Persistence.GameLog,
        where: g.character_id == ^character_id and g.type == ^type,
        order_by: g.id,
        select: g.details
      )
    )
  end

  defp raina do
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")

    map
    |> :sys.get_state()
    |> Map.fetch!(:npcs)
    |> Enum.find(&(&1.row.mob_name == "RouStoreRaina"))
    |> Map.fetch!(:handle)
  end

  # Raina's menu `0x201C {108}`, then the answer `0x201D {1}`: four 0x3C08
  defp open!(zone) do
    {[<<0x1C, 0x20, 0x6C, 0x00>>], zone} = zone |> send!(<<0x0A, 0x20, raina()::little-16>>) |> bodies!()
    {pages, zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
    assert length(pages) == 4
    zone
  end

  # -- tests

  test "an expired item of the inventory goes at the first check, 60 s after the map login (21c, line 185)" do
    {c, p} = player!("expire", "Expire1", %{}, &seed({:character, &1.id}, 9, 27, @boots, 1, boots_attr()))

    # not in the entry burst, still stored
    assert Enum.filter(p.first ++ p.second, &match?(<<0x01, 0x30, _::binary>>, &1)) == []
    assert Factory.item_instances({:character, c.id}) == [{9, 27, @boots, 1}]

    TestClock.set(@t0 + 59_000_000)
    {[], zone} = bodies!(p.zone)

    TestClock.set(@t0 + 60_000_000)
    {bodies, zone} = bodies!(zone)
    assert bodies == [<<0x01, 0x30, 0x1B, 0x24, 0x1B, 0x24, 0xFF, 0xFF>>]
    assert Factory.item_instances({:character, c.id}) == []
    assert [%{"box" => 9, "slot" => 27}] = game_log(c.id, "item_expired")

    leave!([%{p | zone: zone}])
  end

  test "an expired worn item: the wearer gets 0x3002, a player in sight gets the 0x1C04" do
    a_account = TestDriver.account("alice", "Alice", %{login_x: 7238, login_y: 8952})
    seed({:character, a_account.id}, 8, 21, @boots, 1, boots_attr())
    a = in_world(endpoints(), "alice", "Alice", [])
    _b_account = TestDriver.account("bobby", "Bobby", %{login_x: 7300, login_y: 8952})
    b = in_world(endpoints(), "bobby", "Bobby", [])
    {_, a_zone} = bodies!(a.zone)
    {_, b_zone} = bodies!(b.zone)

    TestClock.set(@t0 + 60_000_000)
    {a_bodies, a_zone} = bodies!(a_zone)
    {b_bodies, b_zone} = bodies!(b_zone)
    assert a_bodies == [<<0x02, 0x30, 0x15, 0x20, 0x15, 0xFF, 0xFF>>]
    assert b_bodies == [<<0x04, 0x1C, a.handle::little-16, 21>>]

    assert Factory.item_instances({:character, a_account.id}) == []
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    look = :sys.get_state(map).players[a.handle].equipment
    refute Enum.any?(Persistence.Equipment.worn(look), &(&1.slot == 21))

    leave!([%{a | zone: a_zone}, %{b | zone: b_zone}])
  end

  test "an expired item of the account storage goes at the first check after the storage was opened" do
    {c, p} =
      player!("storex", "StoreX1", @raina, fn c -> seed({:account, c.account_id}, 6, 3, @boots, 1, boots_attr()) end)

    TestClock.set(@t0 + 60_000_000)
    {[], zone} = bodies!(p.zone)
    assert Factory.item_instances({:account, c.account_id}) == [{6, 3, @boots, 1}]

    zone = open!(zone)
    TestClock.set(@t0 + 120_000_000)
    {bodies, zone} = bodies!(zone)
    assert bodies == [<<0x01, 0x30, 0x03, 0x18, 0x03, 0x18, 0xFF, 0xFF>>]
    assert Factory.item_instances({:account, c.account_id}) == []
    assert [%{"box" => 6, "slot" => 3}] = game_log(c.id, "item_expired")

    leave!([%{p | zone: zone}])
  end

  test "the KQ items go after the map login (53, lines 130 and 131); the account storage keeps its one" do
    {c, p} =
      player!("kqitems", "KqItem1", @raina, fn c ->
        seed({:character, c.id}, 9, 0, @kq_potion, 50)
        seed({:character, c.id}, 9, 1, @kq_potion, 40)
        seed({:character, c.id}, 9, 3, @potion, 10)
        seed({:account, c.account_id}, 6, 3, @kq_potion, 20)
      end)

    assert Enum.take(p.second, -2) == [
             <<0x01, 0x30>> <> Base.decode16!("00240024ffff", case: :lower),
             <<0x01, 0x30>> <> Base.decode16!("01240124ffff", case: :lower)
           ]

    assert Factory.item_instances({:character, c.id}) == [{9, 3, @potion, 10}]
    assert Factory.item_instances({:account, c.account_id}) == [{6, 3, @kq_potion, 20}]
    assert length(game_log(c.id, "kq_item_removed")) == 2

    leave!([p])
  end
end
