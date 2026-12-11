defmodule DropTest do
  # End-to-end over real sockets: drop, destroy, pick-up and ground items between test clients on RouN with the test
  # clock. Bytes from test/replay/transcripts: the drop of 26_12_04_53_items-bound-storage-arrange-equip-briefs (line 875
  # the drop menu; lines 3116, 3448 to 3454 and 3831 the pick-up refused for the right, by the other player and in
  # another dimension) and the destroy and the pick-up of 26_11_15_21_items-drop-split-storage-use-shop (lines 1298 and
  # 1303 the destroy, 1113 to 1118 the merge, 4029 the KQ limit, 4315 the full inventory); only the handles, names and
  # cells are the server's own.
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

    for item <- items do
      {slot, item_id, lot, attr} = with_attr(item)
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: attr})
    end

    in_world(endpoints(), account, name, sync: :burst)
  end

  # an item of `enter/5`: `{slot, item_id, lot}` with the default attribute, or with the wire attribute as a fourth element
  defp with_attr({slot, item_id, lot}), do: {slot, item_id, lot, nil}
  defp with_attr({_slot, _item_id, _lot, _attr} = item), do: item

  # A with LeatherBoots in box 9, slot 4 at the captured spot, B in sight; the appears of the entry are read
  defp two(a_attrs \\ %{}, a_items \\ [{4, 0, 1}]) do
    a = enter("alice", "Alice", @spot, a_items, a_attrs)
    b = enter("bobby", "Bobby", {7300, 8952})
    {_, a_zone} = bodies!(a.zone)
    {_, b_zone} = bodies!(b.zone)
    TestClock.set(5_000_000)
    {%{a | zone: a_zone}, %{b | zone: b_zone}}
  end

  defp dropped(handle, dropper, attr, item_id \\ 0),
    do:
      <<0x0A, 0x1C, handle::little-16, item_id::little-16, 7238::little-32, 8952::little-32, dropper::little-16, attr>>

  defp ground_handle(map), do: map |> :sys.get_state() |> Map.fetch!(:ground_items) |> Map.keys() |> hd()

  # drop of the item of slot 4 by A with OK (LeatherBoots unless `req` and `item_id` say another); A's and B's bodies
  # after it
  defp drop!(a, b, map, req \\ @drop_req, item_id \\ 0) do
    {[menu, ack], a_zone} = a.zone |> send!(req) |> bodies!()
    assert op(menu) == 0x3C01
    if item_id == 0, do: assert(menu == @drop_menu)
    assert ack == @ok
    b_zone = nothing!(b.zone)

    {bodies, a_zone} = a_zone |> send!(<<0x02, 0x3C, 0>>) |> bodies!()
    item = ground_handle(map)
    assert bodies == [@emptied, dropped(item, a.handle, 8, item_id), @ok]
    {[other], b_zone} = bodies!(b_zone)
    assert other == dropped(item, a.handle, 0, item_id)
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

  describe "pick-up" do
    # 0x3009 {handle}
    defp pick(handle), do: <<0x09, 0x30, handle::little-16>>

    # 0x300A {item_id, lot, error, handle}
    defp ack(item_id, lot, error, handle),
      do: <<0x0A, 0x30, item_id::little-16, lot::little-32, error::little-16, handle::little-16>>

    # 0x3014 {picker (20 bytes), item_id, lot}
    defp someone(name, item_id, lot),
      do: <<0x14, 0x30>> <> String.pad_trailing(name, 20, <<0>>) <> <<item_id::little-16, lot::little-32>>

    defp gone(handle), do: <<0x05, 0x18, handle::little-16>>

    # the right of the dropper ends at 25 s of the test clock; both read the re-broadcast
    defp right_ended!(a, b) do
      TestClock.set(25_000_000)
      {[_], a_zone} = bodies!(a.zone)
      {[_], b_zone} = bodies!(b.zone)
      {%{a | zone: a_zone}, %{b | zone: b_zone}}
    end

    # the item bytes of the captured 0x3001 of the pick-up of boots (26_12_04_53, line 3454), after its two locations
    @boots_item Base.decode16!("01240124000000000000000000000000000001", case: :lower) |> binary_part(4, 15)

    test "the empty cell, by the other player after the right ended", %{map: map} do
      {a, b} = two(%{}, [{4, 0, 1, binary_part(@boots_item, 2, 13)}])
      {item, a, b} = drop!(a, b, map)
      {a, b} = right_ended!(a, b)

      {bodies, b_zone} = b.zone |> send!(pick(item)) |> bodies!()
      assert bodies == [<<0x01, 0x30, 0x00, 0x24, 0x00, 0x24>> <> @boots_item, ack(0, 1, 0x341, 0xFFFF), gone(item)]

      {bodies, a_zone} = bodies!(a.zone)
      assert bodies == [someone("Bobby", 0, 1), gone(item)]
      assert :sys.get_state(map).ground_items == %{}
      nothing!(a_zone)
      nothing!(b_zone)
      leave!([a, b])
    end

    test "the merge: 3 potions onto a stack of 10", %{map: map} do
      {a, b} = two(%{}, [{0, 3500, 10}, {4, 3500, 3}])
      req = <<0x07, 0x30, 0x2404::little-16, 3::little-32, 7244::little-32, 8954::little-32>>
      {item, a, b} = drop!(a, b, map, req, 3500)

      {bodies, a_zone} = a.zone |> send!(pick(item)) |> bodies!()

      assert bodies == [
               <<0x01, 0x30, 0x00, 0x24, 0x00, 0x24, 0xAC, 0x0D, 0x0D>>,
               ack(3500, 3, 0x341, 0xFFFF),
               gone(item)
             ]

      {bodies, b_zone} = bodies!(b.zone)
      assert bodies == [someone("Alice", 3500, 3), gone(item)]
      nothing!(a_zone)
      nothing!(b_zone)
      leave!([a, b])
    end

    test "no pick-up right: 0x345 and nothing to the dropper", %{map: map} do
      {a, b} = two()
      {item, a, b} = drop!(a, b, map)
      {bodies, b_zone} = b.zone |> send!(pick(item)) |> bodies!()
      assert bodies == [ack(0xFFFF, 0, 0x345, 0xFFFF)]
      assert Map.has_key?(:sys.get_state(map).ground_items, item)
      nothing!(a.zone)
      nothing!(b_zone)
      leave!([a, b])
    end

    test "farther than 125 units: 0x344 (the real client walks to the item)", %{map: map} do
      a = enter("alice", "Alice", @spot, [{4, 0, 1}])
      b = enter("bobby", "Bobby", {7400, 8952})
      {_, a_zone} = bodies!(a.zone)
      {_, b_zone} = bodies!(b.zone)
      TestClock.set(5_000_000)
      {item, a, b} = drop!(%{a | zone: a_zone}, %{b | zone: b_zone}, map)
      {a, b} = right_ended!(a, b)

      {bodies, b_zone} = b.zone |> send!(pick(item)) |> bodies!()
      assert bodies == [ack(0xFFFF, 0, 0x344, 0xFFFF)]
      assert Map.has_key?(:sys.get_state(map).ground_items, item)
      nothing!(a.zone)
      nothing!(b_zone)
      leave!([a, b])
    end

    test "another dimension: 0x343", %{map: map} do
      b = enter("bobby", "Bobby", @spot, [{4, 0, 1}], %{admin_level: 100})
      a = enter("alice", "Alice", {7300, 8952})
      {_, a_zone} = bodies!(a.zone)
      {_, b_zone} = bodies!(b.zone)
      TestClock.set(5_000_000)
      {item, b, a} = drop!(%{b | zone: b_zone}, %{a | zone: a_zone}, map)
      {_, b_zone} = b.zone |> send!(line("&dimension 1")) |> bodies!()

      {bodies, b_zone} = b_zone |> send!(pick(item)) |> bodies!()
      assert bodies == [ack(0xFFFF, 0, 0x343, 0xFFFF)]
      assert Map.has_key?(:sys.get_state(map).ground_items, item)
      nothing!(b_zone)
      leave!([a, b])
    end

    test "an unknown handle: 0x34B with the requested handle" do
      {a, b} = two()
      {bodies, a_zone} = a.zone |> send!(pick(13_499)) |> bodies!()
      assert bodies == [ack(0xFFFF, 0, 0x34B, 13_499)]
      nothing!(a_zone)
      nothing!(b.zone)
      leave!([a, b])
    end

    test "the pick-up limit of a kingdom quest item: 0x34A, the item stays", %{map: map} do
      # the KQ items are made after the map login (the captured &makeitem, 21 lines 653 and 655): the login removes them
      {a, b} = two(%{admin_level: 100}, for(slot <- 0..3, do: {slot, 0, 1}))
      {[_], a_zone} = a.zone |> send!(line("&makeitem KQ_Ice01")) |> bodies!()
      {[_], a_zone} = a_zone |> send!(line("&makeitem KQ_Ice01")) |> bodies!()
      {item, a, b} = drop!(%{a | zone: a_zone}, b, map, @drop_req, 57_001)

      {bodies, a_zone} = a.zone |> send!(pick(item)) |> bodies!()
      assert bodies == [ack(0xFFFF, 0, 0x34A, 0xFFFF)]
      assert Map.has_key?(:sys.get_state(map).ground_items, item)
      nothing!(a_zone)
      nothing!(b.zone)
      leave!([a, b])
    end

    test "a full inventory: 0x346", %{map: map} do
      a = enter("alice", "Alice", @spot, [{4, 0, 1}])
      b = enter("bobby", "Bobby", {7300, 8952}, for(slot <- 0..47, do: {slot, 0, 1}))
      {_, a_zone} = bodies!(a.zone)
      {_, b_zone} = bodies!(b.zone)
      TestClock.set(5_000_000)
      {item, a, b} = drop!(%{a | zone: a_zone}, %{b | zone: b_zone}, map)
      {a, b} = right_ended!(a, b)

      {bodies, b_zone} = b.zone |> send!(pick(item)) |> bodies!()
      assert bodies == [ack(0xFFFF, 0, 0x346, 0xFFFF)]
      assert Map.has_key?(:sys.get_state(map).ground_items, item)
      nothing!(a.zone)
      nothing!(b_zone)
      leave!([a, b])
    end

    test "a race: the first pick-up wins, the second is 0x34B with the item handle", %{map: map} do
      {a, b} = two()
      {item, a, b} = drop!(a, b, map)
      {a, b} = right_ended!(a, b)

      {[_, ok, _], a_zone} = a.zone |> send!(pick(item)) |> bodies!()
      assert ok == ack(0, 1, 0x341, 0xFFFF)
      {bodies, b_zone} = b.zone |> send!(pick(item)) |> bodies!()

      assert bodies == [someone("Alice", 0, 1), gone(item), ack(0xFFFF, 0, 0x34B, item)]

      nothing!(a_zone)
      nothing!(b_zone)
      leave!([a, b])
    end
  end

  defp decoded(body) do
    {:ok, packet} = Proto.decode(body)
    packet
  end
end
