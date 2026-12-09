defmodule SoulStoneTest do
  # End-to-end over real sockets: the soul stone window, purchase and use (docs/technical/flows/soul-stones.md).
  # Players from the test driver; the bytes are the captured payloads of scenario 53 (§29.5, transcript
  # 26_12_04_53_items-bound-storage-arrange-equip-briefs) and scenario 21 (§20.3, §27.8, transcript
  # 26_11_15_21_items-drop-split-storage-use-shop), by file line.
  use ExUnit.Case, async: false
  import Ecto.Query
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @transcripts Path.expand("replay/transcripts", __DIR__)
  @t53 "26_12_04_53_items-bound-storage-arrange-equip-briefs.txt"
  @t21 "26_11_15_21_items-drop-split-storage-use-shop.txt"

  # RouN: Julia (7305, 8999, Merchant SoulStone, mob id 29); the point is within 1000 units of her
  @julia %{login_x: 7305, login_y: 9050}
  @cleric %{class: 6, level: 33, hp: 633, sp: 738, hp_stones: 15, sp_stones: 51}

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    # a Zone connection of the previous test saves while it ends
    :ok = TestSessions.empty_accounts()
    %{map: map}
  end

  # -- helpers

  # the body (opcode and payload) of a server packet of a transcript, by file line (1-based)
  defp captured(file, line) do
    [_time, _conn, "S", "0x" <> op, hex] =
      @transcripts |> Path.join(file) |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    payload = if hex == "-", do: <<>>, else: Base.decode16!(hex, case: :lower)
    <<String.to_integer(op, 16)::little-16, payload::binary>>
  end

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

  defp npc_handle(mob_name) do
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.mob_name == mob_name)) |> Map.fetch!(:handle)
  end

  # Stands in for the GM command &sethp of issue 186: the HP and SP of the live player on the map instance.
  defp set_points(map, handle, hp, sp) do
    :sys.replace_state(map, fn state ->
      update_in(state.players[handle], &%{&1 | character: %{&1.character | hp: hp, sp: sp}})
    end)
  end

  defp stored(id) do
    Persistence.Repo.active().one!(
      from(c in Persistence.Character, where: c.id == ^id, select: {c.money, c.hp_stones, c.sp_stones})
    )
  end

  defp log_count(id, type) do
    Persistence.Repo.active().aggregate(
      from(g in Persistence.GameLog, where: g.character_id == ^id and g.type == ^type),
      :count
    )
  end

  defp open_julia!(zone) do
    {[<<0x1C, 0x20, 0x1D, 0x00>>], zone} =
      zone |> send!(<<0x0A, 0x20, npc_handle("RouSoulMctJulia")::little-16>>) |> bodies!()

    {[window], zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
    {window, zone}
  end

  # -- tests

  test "four HP stones one by one (§29.5): the window and the captured answers, byte for byte" do
    p =
      in_world(endpoints(), "stones", "Stones", create: Map.merge(@julia, %{level: 40, hp_stones: 15, money: 101_000}))

    assert [ack] = for(<<0x02, 0x18, _::binary>> = body <- p.first, do: body)
    assert {:ok, %Proto.Packets.MapLoginAck{param: %{max_hp_stone: 170, max_sp_stone: 84}}} = Proto.decode(ack)

    {window, zone} = open_julia!(p.zone)
    assert window == captured(@t53, 595)

    zone =
      for first <- [601, 605, 613, 617], reduce: zone do
        zone ->
          {bodies, zone} = zone |> send!(<<0x01, 0x50, 1, 0>>) |> bodies!()
          assert bodies == Enum.map(first..(first + 2), &captured(@t53, &1))
          zone
      end

    assert stored(p.id) == {100_680, 19, 0}
    assert log_count(p.id, "soul_stones_bought") == 4
    leave!([%{p | zone: zone}])
  end

  test "use (§20.3, §27.8): the heals to the user, 0x500B / 0x500C to the second client in sight", %{map: map} do
    a = in_world(endpoints(), "stonea", "StoneA", create: Map.merge(@julia, @cleric))
    b = in_world(endpoints(), "stoneb", "StoneB", create: %{login_x: 7305, login_y: 9150})
    {_, a_zone} = bodies!(a.zone)
    {_, b_zone} = bodies!(b.zone)
    set_points(map, a.handle, 1, 1)

    {a_bodies, a_zone} = a_zone |> send!(<<0x07, 0x50>>) |> bodies!()
    assert a_bodies == [<<0x08, 0x50>>, <<0x0E, 0x24, 444::little-32, 2::little-16>>]
    {b_bodies, b_zone} = bodies!(b_zone)
    assert b_bodies == [<<0x0B, 0x50, a.handle::little-16>>]

    {a_bodies, a_zone} = a_zone |> send!(<<0x09, 0x50>>) |> bodies!()
    assert a_bodies == [<<0x0A, 0x50>>, captured(@t21, 3943)]
    {b_bodies, b_zone} = bodies!(b_zone)
    assert b_bodies == [<<0x0C, 0x50, a.handle::little-16>>]

    assert stored(a.id) == {0, 14, 50}
    assert log_count(a.id, "soul_stone_used") == 2
    leave!([%{a | zone: a_zone}, %{b | zone: b_zone}])
  end

  describe "with the test clock" do
    setup do
      Application.put_env(:pinata, :clock_source, TestClock)
      TestClock.set(1_000_000)

      on_exit(fn ->
        Application.delete_env(:pinata, :clock_source)
        TestClock.reset()
      end)
    end

    test "cooldown and queue: a queued use fires at 7 s; one whose HP is full then spends nothing (Z30-B2)",
         %{map: map} do
      t = 1_000_000
      p = in_world(endpoints(), "stonec", "StoneC", create: Map.merge(@julia, @cleric))
      {_, zone} = bodies!(p.zone)

      set_points(map, p.handle, 1, 1)

      {[<<0x08, 0x50>>, <<0x0E, 0x24, 444::little-32, 2::little-16>>], zone} =
        zone |> send!(<<0x07, 0x50>>) |> bodies!()

      # in the cooldown: nothing
      TestClock.set(t + 1_000_000)
      set_points(map, p.handle, 1, 1)
      {[], zone} = zone |> send!(<<0x07, 0x50>>) |> bodies!()

      # in the queue window: nothing at once, nothing spent
      TestClock.set(t + 5_500_000)
      {[], zone} = zone |> send!(<<0x07, 0x50>>) |> bodies!()
      assert stored(p.id) == {0, 14, 51}

      # the queued use fires at 7 s
      TestClock.set(t + 7_000_000)
      {[<<0x08, 0x50>>, <<0x0E, 0x24, 444::little-32, 3::little-16>>], zone} = bodies!(zone)
      assert stored(p.id) == {0, 13, 51}

      # queued again, but the HP is full when it fires: nothing sent, no stone spent
      TestClock.set(t + 12_500_000)
      set_points(map, p.handle, 1, 1)
      {[], zone} = zone |> send!(<<0x07, 0x50>>) |> bodies!()
      set_points(map, p.handle, 633, 738)
      TestClock.set(t + 14_000_000)
      {[], zone} = bodies!(zone)
      assert stored(p.id) == {0, 13, 51}
      assert log_count(p.id, "soul_stone_used") == 2

      leave!([%{p | zone: zone}])
    end
  end

  test "a use before the world sends nothing; a purchase without an open NPC answers 0x5005 {0x741}" do
    loading =
      in_world(endpoints(), "stoned", "StoneD", create: Map.merge(@julia, @cleric), complete: false, sync: :burst)

    {[], loading_zone} = loading.zone |> send!(<<0x07, 0x50>>) |> bodies!()
    leave!([%{loading | zone: loading_zone}])

    p = in_world(endpoints(), "stonee", "StoneE", create: Map.merge(@julia, %{money: 1000}))
    {_, zone} = bodies!(p.zone)
    {[<<0x05, 0x50, 0x41, 0x07>>], zone} = zone |> send!(<<0x01, 0x50, 1, 0>>) |> bodies!()
    assert stored(p.id) == {1000, 0, 0}
    leave!([%{p | zone: zone}])
  end
end
