defmodule DropTest do
  # End-to-end over real sockets: drop, destroy and ground items between test clients on RouN with the test clock.
  # Bytes from test/replay/transcripts: the drop of 26_12_04_53_items-bound-storage-arrange-equip-briefs (line 875 the
  # drop menu) and the destroy of 26_11_15_21_items-drop-split-storage-use-shop (lines 1298 and 1303); only the
  # handles are the server's own.
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @spot {7238, 8952}
  # 0x3007 of the capture: slot 0x2404 (box 9, slot 4), lot 1, loc 7244 / 8954
  @drop_req <<0x07, 0x30>> <> Base.decode16!("0424010000004c1c0000fa220000", case: :lower)
  # the drop menu 0x3C01 at (7238, 8952), line 875
  @drop_menu <<0x01, 0x3C>> <>
               Base.decode16!(
                 "446f20796f752077616e7420746f206469736361726420746865206974656d3f00000000000000000000000000000000" <>
                   "000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000" <>
                   "000000000000000000000000000000000000000000000000000000000000000000ffff461c0000f8220000e80302004f" <>
                   "4b0000000000000000000000000000000000000000000000000000000000000143616e63656c00000000000000000000" <>
                   "00000000000000000000000000000000",
                 case: :lower
               )
  @ok <<0x08, 0x30, 0x01, 0x03>>
  @cancelled <<0x25, 0x30, 0x29, 0x18>>
  @emptied <<0x01, 0x30>> <> Base.decode16!("04240424ffff", case: :lower)

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    :ok = TestSessions.empty_accounts()
    clear(map)
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_000_000)

    on_exit(fn ->
      Application.delete_env(:pinata, :clock_source)
      TestClock.reset()
      clear(map)
    end)

    %{map: map}
  end

  # every ground item off the shared RouN instance: a leftover would show up in the entry bursts of other tests
  defp clear(map) do
    :sys.replace_state(map, fn state ->
      grid =
        Enum.reduce(state.ground_items, state.grid, fn {h, item}, grid ->
          Zone.Grid.delete(grid, h, {item.x, item.y})
        end)

      %{state | ground_items: %{}, grid: grid}
    end)
  end

  # -- helpers

  defp send!(client, body) when is_binary(body) do
    {:ok, client} = TestClient.send_raw(client, body)
    client
  end

  defp op(<<lo, hi, _::binary>>), do: hi * 256 + lo

  defp until!(client, opcode, acc \\ []) do
    assert {:ok, body, client} = TestClient.recv_raw(client)
    if op(body) == opcode, do: {Enum.reverse([body | acc]), client}, else: until!(client, opcode, [body | acc])
  end

  # the bodies the server sent before the answer of a heartbeat, NPC appears (0x1C08) left out
  defp bodies!(client) do
    client = send!(client, <<0x04, 0x08>>)
    {bodies, client} = until!(client, 0x0805)
    {bodies |> Enum.drop(-1) |> Enum.reject(&(op(&1) == 0x1C08)), client}
  end

  defp nothing!(client) do
    {bodies, client} = bodies!(client)
    assert bodies == []
    client
  end

  # the character with its items (`{slot, item_id, lot}`, box 9), in the world
  defp enter(account, name, {x, y}, items \\ [], attrs \\ %{}) do
    {:ok, id} = Persistence.create_account(account, "pw")
    attrs = Map.merge(%{slot: 0, name: name, login_map: "RouN", login_x: x, login_y: y, hp: 52, sp: 10}, attrs)
    c = Factory.character(id, attrs)

    for {slot, item_id, lot} <- items,
        do:
          Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

    in_world(endpoints(), account, name, sync: :burst)
  end

  # A with LeatherBoots in box 9, slot 4 at the captured spot, B in sight; the appears of the entry are read
  defp two(a_attrs \\ %{}, a_items \\ [{4, 0, 1}]) do
    a = enter("alice", "Alice", @spot, a_items, a_attrs)
    b = enter("bobby", "Bobby", {7300, 8952})
    {_, a_zone} = bodies!(a.zone)
    {_, b_zone} = bodies!(b.zone)
    TestClock.set(5_000_000)
    {%{a | zone: a_zone}, %{b | zone: b_zone}}
  end

  defp dropped(handle, dropper, attr),
    do: <<0x0A, 0x1C, handle::little-16, 0::little-16, 7238::little-32, 8952::little-32, dropper::little-16, attr>>

  defp ground_handle(map), do: map |> :sys.get_state() |> Map.fetch!(:ground_items) |> Map.keys() |> hd()

  # drop of LeatherBoots by A with OK; A's and B's bodies after it
  defp drop!(a, b, map) do
    {[menu, ack], a_zone} = a.zone |> send!(@drop_req) |> bodies!()
    assert menu == @drop_menu
    assert ack == @ok
    b_zone = nothing!(b.zone)

    {bodies, a_zone} = a_zone |> send!(<<0x02, 0x3C, 0>>) |> bodies!()
    item = ground_handle(map)
    assert bodies == [@emptied, dropped(item, a.handle, 8), @ok]
    {[other], b_zone} = bodies!(b_zone)
    assert other == dropped(item, a.handle, 0)
    {item, %{a | zone: a_zone}, %{b | zone: b_zone}}
  end

  defp line(content), do: <<0x01, 0x20, 0, byte_size(content), content::binary>>

  # -- tests

  test "drop: the menu, 0x3001, 0x1C0A with bit 8 for the dropper and 0 for the other; the right ends; vanish",
       %{map: map} do
    {a, b} = two()
    {item, a, b} = drop!(a, b, map)

    TestClock.set(24_900_000)
    a_zone = nothing!(a.zone)
    b_zone = nothing!(b.zone)

    TestClock.set(25_000_000)
    {[again], a_zone} = bodies!(a_zone)
    assert again == dropped(item, a.handle, 8)
    {[again], b_zone} = bodies!(b_zone)
    assert again == dropped(item, a.handle, 8)

    TestClock.set(64_900_000)
    a_zone = nothing!(a_zone)
    b_zone = nothing!(b_zone)

    TestClock.set(65_000_000)
    assert {[<<0x05, 0x18, ^item::little-16>>], _} = bodies!(a_zone)
    assert {[<<0x05, 0x18, ^item::little-16>>], _} = bodies!(b_zone)
    assert :sys.get_state(map).ground_items == %{}
    leave!([a, b])
  end

  test "Cancel: 0x3025 {0x1829} and nothing else" do
    {a, b} = two()
    {[_menu, @ok], a_zone} = a.zone |> send!(@drop_req) |> bodies!()
    {[cancelled], a_zone} = a_zone |> send!(<<0x02, 0x3C, 1>>) |> bodies!()
    assert cancelled == @cancelled
    nothing!(a_zone)
    nothing!(b.zone)
    leave!([a, b])
  end

  test "a newcomer gets the ground items in sight as 0x1C0B behind the 0x1C09 / 0x1C07 batches, bit 0",
       %{map: map} do
    {a, b} = two()
    {item, a, b} = drop!(a, b, map)
    c = enter("carol", "Carol", {7238, 9000})

    sight = Enum.filter(c.second, &(op(&1) in [0x1C07, 0x1C09, 0x1C0B]))
    assert [_ | _] = Enum.filter(sight, &(op(&1) == 0x1C07))
    assert List.last(sight) == <<0x0B, 0x1C, 1>> <> binary_part(dropped(item, a.handle, 0), 2, 15)
    assert Enum.count(sight, &(op(&1) == 0x1C0B)) == 1
    leave!([a, b, c])
  end

  test "the dimension exchange: 0x1805 on leaving, no re-broadcast while away, 0x1C0A on return", %{map: map} do
    # B is a GM and drops; A stays in dimension 0
    b = enter("bobby", "Bobby", @spot, [{4, 0, 1}], %{admin_level: 100})
    a = enter("alice", "Alice", {7300, 8952})
    {_, a_zone} = bodies!(a.zone)
    {_, b_zone} = bodies!(b.zone)
    TestClock.set(5_000_000)
    {item, b, a} = drop!(%{b | zone: b_zone}, %{a | zone: a_zone}, map)

    {bodies, b_zone} = b.zone |> send!(line("&dimension 1")) |> bodies!()
    assert List.last(bodies) == <<0x05, 0x18, item::little-16>>
    assert <<0x0E, 0x1C, a.handle::little-16>> in bodies
    assert Enum.all?(Enum.drop(bodies, -1), &(op(&1) == 0x1C0E))
    {[gone], a_zone} = bodies!(a.zone)
    assert gone == <<0x05, 0x18, b.handle::little-16>>

    TestClock.set(25_000_000)
    {[again], a_zone} = bodies!(a_zone)
    assert again == dropped(item, b.handle, 8)
    b_zone = nothing!(b_zone)

    {bodies, b_zone} = b_zone |> send!(line("&dimension 0")) |> bodies!()
    assert List.last(bodies) == dropped(item, b.handle, 8)
    assert [%Proto.Packets.BriefinfoLogincharacterCmd{}] = for(<<0x06, 0x1C, _::binary>> = x <- bodies, do: decoded(x))
    {[appear], _a_zone} = bodies!(a_zone)
    assert op(appear) == 0x1C06
    nothing!(b_zone)
    leave!([a, b])
  end

  test "a part of a stack: 0x3008 {0x303} at once, no menu" do
    {a, b} = two(%{}, [{4, 3500, 10}])
    req = <<0x07, 0x30, 0x2404::little-16, 9::little-32, 7244::little-32, 8954::little-32>>
    {[refused], a_zone} = a.zone |> send!(req) |> bodies!()
    assert refused == <<0x08, 0x30, 0x03, 0x03>>
    nothing!(a_zone)
    leave!([a, b])
  end

  test "destroy: two menus, then 0x3001 and 0x3024; nothing to the other player" do
    {a, b} = two(%{}, [{4, 2530, 1}])
    {[first, @ok], a_zone} = a.zone |> send!(@drop_req) |> bodies!()

    assert {:ok, %Proto.Packets.MenuServermenuReq{x: 7238, y: 8952} = first} = Proto.decode(first)
    assert first.title == "If you discard this item, it will automatically be destroyed."

    {[second], a_zone} = a_zone |> send!(<<0x02, 0x3C, 0>>) |> bodies!()
    assert {:ok, %Proto.Packets.MenuServermenuReq{x: 7238, y: 8952} = second} = Proto.decode(second)
    assert second.title == "Do you want to destory the selected item?"
    assert %{second | title: first.title} == first

    {bodies, a_zone} = a_zone |> send!(<<0x02, 0x3C, 0>>) |> bodies!()
    assert bodies == [@emptied, <<0x24, 0x30>>]
    nothing!(a_zone)
    nothing!(b.zone)
    leave!([a, b])
  end

  test "an item that may be neither dropped nor deleted: 0x30D; a second request with the menu open: 0x13C1" do
    {a, b} = two(%{}, [{4, 0, 1}, {5, 3487, 1}])
    stone = <<0x07, 0x30, 0x2405::little-16, 1::little-32, 0::little-32, 0::little-32>>
    {[refused], a_zone} = a.zone |> send!(stone) |> bodies!()
    assert refused == <<0x08, 0x30, 0x0D, 0x03>>

    {[_menu, @ok], a_zone} = a_zone |> send!(@drop_req) |> bodies!()
    {[busy], a_zone} = a_zone |> send!(@drop_req) |> bodies!()
    assert busy == <<0x08, 0x30, 0xC1, 0x13>>
    nothing!(a_zone)
    leave!([a, b])
  end

  defp decoded(body) do
    {:ok, packet} = Proto.decode(body)
    packet
  end
end
