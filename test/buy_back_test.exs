defmodule BuyBackTest do
  # End-to-end over real sockets: the buy-back list and `0x3059` (docs/technical/flows/buy-back.md). Players from the
  # test driver. Bytes: 26_12_04_53_items-bound-storage-arrange-equip-briefs (file lines 462 to 475 and 499 to 508,
  # capture-validation §29.5), 26_11_16_46_items-merge-buyback-refusals (file lines 275 to 286, 359 to 361 and 527,
  # 528, §26.3 to §26.5). The captured `0x305C` carries stale bytes behind the attribute (P02-B16): the tests compare
  # the bytes up to the end of the attribute and expect zeros behind it. The captured `0x3004 6b36` of line 360 is the
  # Z04-B2 answer the rebuild fixes: it sends `0x305A {0x366B}`. `0x366C` is not captured.
  use ExUnit.Case, async: false
  import Ecto.Query
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1, complete: 1]

  @moduletag capture_log: true

  @transcripts Path.expand("replay/transcripts", __DIR__)
  @t29 Path.join(@transcripts, "26_12_04_53_items-bound-storage-arrange-equip-briefs.txt")
  @t26 Path.join(@transcripts, "26_11_16_46_items-merge-buyback-refusals.txt")

  # RouN: Blacksmith James (5645, 8824, Merchant Weapon) and Julia (7305, 8999, Merchant SoulStone)
  @smiths %{login_x: 5680, login_y: 8680}
  @julia %{login_x: 7305, login_y: 9050}

  @end_of_trade <<0x0B, 0x20>>

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    on_exit(&rename_back/0)
    :ok
  end

  # -- helpers

  # the payload of a server packet of a transcript, by file line (1-based)
  defp captured(transcript, line, opcode) do
    [_time, _conn, "S", ^opcode, hex | _rest] =
      transcript |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    Base.decode16!(hex, case: :lower)
  end

  # a captured 0x305C with the stale bytes behind the attribute zeroed (P02-B16): the body, 105 payload bytes
  defp zeroed(payload) do
    used = Replay.Items.sell_tail(payload)
    <<0x5C, 0x30>> <> binary_part(payload, 0, used) <> <<0::size((105 - used) * 8)>>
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

  defp click(zone, npc), do: send!(zone, <<0x0A, 0x20, npc::little-16>>)

  # the character with its cen and the seeded inventory cells {slot, item, lot} or {slot, item, lot, attr bytes}, in
  # the world; an admin for &linkto
  defp player!(money, seeds, place \\ @smiths, attrs \\ %{}) do
    c = TestDriver.account("buyback", "Back1", Map.merge(place, Map.merge(%{money: money, admin_level: 100}, attrs)))

    for seed <- seeds do
      {slot, item_id, lot, attr} = if tuple_size(seed) == 3, do: Tuple.insert_at(seed, 3, nil), else: seed

      :stored =
        Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: attr})
    end

    {c.id, in_world(endpoints(), "buyback", "Back1", [])}
  end

  defp key_at(id, slot),
    do:
      Persistence.Repo.active().one!(
        from(i in Persistence.ItemInstance,
          where: i.character_id == ^id and i.box == 9 and i.slot == ^slot,
          select: i.id
        )
      )

  # James's menu and his weapon window; the bodies after the window
  defp open_james!(zone) do
    {[<<0x1C, 0x20, 0x1C, 0x00>>], zone} = zone |> click(npc_handle("RouSmithJames")) |> bodies!()
    {[<<0x09, 0x3C, _::binary>> | rest], zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
    {rest, zone}
  end

  defp sell!(zone, slot, lot), do: zone |> send!(<<0x06, 0x30, slot, lot::little-32>>) |> bodies!()
  defp back!(zone, handle), do: zone |> send!(<<0x59, 0x30, handle::little-16>>) |> bodies!()

  defp rename_back do
    repo = Persistence.Repo.active()

    if match?({:ok, _}, repo.query("SELECT 1 FROM game_log_off")),
      do: repo.query!("ALTER TABLE game_log_off RENAME TO game_log")
  end

  # -- tests

  test "§29.5: sell 1 of 10 and the other 9, buy back handle 1 into the empty cell, handle 0 merged" do
    {id, p} = player!(1000, [{0, 3501, 10}])
    key = key_at(id, 0)
    {[], zone} = open_james!(p.zone)

    {bodies, zone} = sell!(zone, 0, 1)

    assert bodies == [
             <<0x33, 0x10>> <> captured(@t29, 463, "0x1033"),
             <<0x01, 0x30>> <> captured(@t29, 464, "0x3001"),
             zeroed(captured(@t29, 465, "0x305C")),
             <<0x05, 0x30, 0x81, 0x03>>
           ]

    # the 0x305C is 105 payload bytes: handle, item ID, the attribute, then zeros only
    assert [_, _, <<0x5C, 0x30, 0, 0, 0xAD, 0x0D, 0x01, tail::binary>>, _] = bodies
    assert byte_size(tail) == 100 and tail == <<0::800>>

    {bodies, zone} = sell!(zone, 0, 9)

    assert bodies == [
             <<0x33, 0x10>> <> captured(@t29, 472, "0x1033"),
             <<0x01, 0x30>> <> captured(@t29, 473, "0x3001"),
             zeroed(captured(@t29, 474, "0x305C")),
             <<0x05, 0x30, 0x81, 0x03>>
           ]

    assert Factory.item_instances({:character, id}) == []

    {bodies, zone} = back!(zone, 1)

    assert bodies == [
             <<0x33, 0x10>> <> captured(@t29, 500, "0x1033"),
             <<0x01, 0x30>> <> captured(@t29, 501, "0x3001"),
             <<0x5D, 0x30>> <> captured(@t29, 502, "0x305D"),
             <<0x5A, 0x30>> <> captured(@t29, 503, "0x305A")
           ]

    {bodies, zone} = back!(zone, 0)

    assert bodies == [
             <<0x33, 0x10>> <> captured(@t29, 505, "0x1033"),
             <<0x01, 0x30>> <> captured(@t29, 506, "0x3001"),
             <<0x5D, 0x30>> <> captured(@t29, 507, "0x305D"),
             <<0x5A, 0x30>> <> captured(@t29, 508, "0x305A")
           ]

    # the whole sale of the stack returned under the key the stack had before the first sale
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 10}]
    assert key_at(id, 0) == key
    assert Factory.cen(id) == 1000
    leave!([%{p | zone: zone}])
  end

  test "§26.3: boots sold from slot 2 and bought back land in cell 0 under the key of slot 2" do
    <<_cell::binary-4, _item::binary-2, attr::binary>> = captured(@t26, 284, "0x3001")
    {id, p} = player!(0, [{1, 3000, 1}, {2, 0, 1, attr}])
    key = key_at(id, 2)
    {[], zone} = open_james!(p.zone)

    {bodies, zone} = sell!(zone, 2, 1)

    assert bodies == [
             <<0x33, 0x10>> <> captured(@t26, 276, "0x1033"),
             <<0x01, 0x30>> <> captured(@t26, 277, "0x3001"),
             zeroed(captured(@t26, 278, "0x305C")),
             <<0x05, 0x30, 0x81, 0x03>>
           ]

    {bodies, zone} = back!(zone, 0)

    assert bodies == [
             <<0x33, 0x10>> <> captured(@t26, 283, "0x1033"),
             <<0x01, 0x30>> <> captured(@t26, 284, "0x3001"),
             <<0x5D, 0x30>> <> captured(@t26, 285, "0x305D"),
             <<0x5A, 0x30>> <> captured(@t26, 286, "0x305A")
           ]

    assert Factory.item_instances({:character, id}) == [{9, 0, 0, 1}, {9, 1, 3000, 1}]
    assert key_at(id, 0) == key
    leave!([%{p | zone: zone}])
  end

  test "0x3669 without an open NPC; the entry stays: the next shop opens with 0x305B and buys it back" do
    {id, p} = player!(1000, [{0, 3501, 10}])
    {[], zone} = open_james!(p.zone)
    {_bodies, zone} = sell!(zone, 0, 4)
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 6}]

    {[], zone} = zone |> send!(@end_of_trade) |> bodies!()

    # the refusal of 0x3059 without an open NPC (the original answers 0x3671 here: assumption 3)
    {bodies, zone} = back!(zone, 0)
    assert bodies == [<<0x5A, 0x30, 0x69, 0x36>>]
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 6}]

    # the window, then the list: one element of the entry (handle 0, item 3501, the attribute of lot 4)
    {[<<0x5B, 0x30, 1, size, 0, 0, 0xAD, 0x0D, attr::binary>>], zone} = open_james!(zone)
    assert attr == <<4>>
    assert size == 4 + byte_size(attr)

    {[_cen, _cell, <<0x5D, 0x30, 0, 0>>, <<0x5A, 0x30, 0x68, 0x36>>], zone} = back!(zone, 0)
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 10}]
    leave!([%{p | zone: zone}])
  end

  test "0x3671 at an NPC that keeps no list (Julia, the soul stone merchant)" do
    {id, p} = player!(1000, [{0, 3501, 10}], @julia, %{class: 1, level: 40})
    {[<<0x1C, 0x20, _::binary>>], zone} = p.zone |> click(npc_handle("RouSoulMctJulia")) |> bodies!()
    {[<<0x05, 0x3C, _::binary>>], zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()

    assert {[<<0x5A, 0x30, 0x71, 0x36>>], zone} = back!(zone, 0)
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 10}]
    leave!([%{p | zone: zone}])
  end

  test "0x366A: no entry with the handle; every later sale still gets its handle" do
    {id, p} = player!(1000, [{0, 3501, 10}])
    {[], zone} = open_james!(p.zone)

    assert {[<<0x5A, 0x30, 0x6A, 0x36>>], zone} = back!(zone, 0)
    {_bodies, zone} = sell!(zone, 0, 1)
    assert {[<<0x5A, 0x30, 0x6A, 0x36>>], zone} = back!(zone, 7)
    assert {[<<0x5A, 0x30, 0x6A, 0x36>>], zone} = back!(zone, 0xFFFF)
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 9}]
    leave!([%{p | zone: zone}])
  end

  # Z04-B2: the original answered the level refusal with the purchase answer `0x3004 6b36` (file line 360), which the
  # client ignores; the rebuild sends 0x305A {0x366B}. The earrings NormalEar117 (BuyDemandLv 117).
  test "0x366B: the level is below BuyDemandLv; the entry stays" do
    {id, p} = player!(1000, [{0, 64_663, 1}])
    {[], zone} = open_james!(p.zone)
    {_bodies, zone} = sell!(zone, 0, 1)
    assert Factory.item_instances({:character, id}) == []
    cen = Factory.cen(id)

    assert {[<<0x5A, 0x30, 0x6B, 0x36>>], zone} = back!(zone, 0)
    assert {[<<0x5A, 0x30, 0x6B, 0x36>>], zone} = back!(zone, 0)
    assert Factory.item_instances({:character, id}) == []
    assert Factory.cen(id) == cen
    leave!([%{p | zone: zone}])
  end

  # not captured: a purse below the price
  test "0x366C: not enough cen; the entry stays" do
    {id, p} = player!(0, [{0, 3501, 1}])
    {[], zone} = open_james!(p.zone)
    {_bodies, zone} = sell!(zone, 0, 1)
    {_bodies, zone} = zone |> send!(<<0x03, 0x30, 0xEF, 0x02, 1, 0, 0, 0>>) |> bodies!()
    assert Factory.cen(id) == 51

    assert {[<<0x5A, 0x30, 0x6C, 0x36>>], zone} = back!(zone, 0)
    assert {[<<0x5A, 0x30, 0x6C, 0x36>>], zone} = back!(zone, 0)
    assert Factory.cen(id) == 51
    assert Factory.item_instances({:character, id}) == [{9, 0, 751, 1}]
    leave!([%{p | zone: zone}])
  end

  # file line 528: 0x305A {0x366D}
  test "0x366D: the inventory is full; the entry stays" do
    {id, p} = player!(100, for(slot <- 0..47, do: {slot, 751, 1}))
    {[], zone} = open_james!(p.zone)
    {_bodies, zone} = sell!(zone, 47, 1)
    {[_, _, <<0x04, 0x30, 0x01, 0x02>>], zone} = zone |> send!(<<0x03, 0x30, 0xEF, 0x02, 1, 0, 0, 0>>) |> bodies!()
    cen = Factory.cen(id)

    assert {[bytes], zone} = back!(zone, 0)
    assert bytes == <<0x5A, 0x30>> <> captured(@t26, 528, "0x305A")
    assert {[^bytes], zone} = back!(zone, 0)
    assert Factory.cen(id) == cen
    assert length(Factory.item_instances({:character, id})) == 48
    leave!([%{p | zone: zone}])
  end

  test "the list ends at a map change: no 0x305B, the old handle is unknown" do
    {id, p} = player!(1000, [{0, 3501, 10}])
    {[], zone} = open_james!(p.zone)
    {_bodies, zone} = sell!(zone, 0, 4)

    zone =
      zone
      |> send!(line("&linkto RouN 5680 8680"))
      |> recv!(<<0x09, 0x18, 150::little-16, 5680::little-32, 8680::little-32>>)
      |> complete()

    # the shop window without a 0x305B
    {[], zone} = open_james!(zone)
    assert {[<<0x5A, 0x30, 0x6A, 0x36>>], zone} = back!(zone, 0)
    assert Factory.item_instances({:character, id}) == [{9, 0, 3501, 6}]
    leave!([%{p | zone: zone}])
  end

  defp line(content), do: <<0x01, 0x20, 0, byte_size(content), content::binary>>

  defp recv!(client, body) do
    assert {:ok, ^body, client} = TestClient.recv_raw(client)
    client
  end
end
