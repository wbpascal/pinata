defmodule StorageTest do
  # End-to-end over real sockets: the account storage (docs/technical/flows/storage.md). Players from the test driver;
  # the requests and answers are the captured bytes of 26_11_16_46_items-merge-buyback-refusals (the pages of 0x3C08,
  # file lines 597 to 600; deposit 198 to 200; withdrawal 841 to 843) and
  # 26_12_04_53_items-bound-storage-arrange-equip-briefs (file lines 166 to 167, 299 to 300, 314 to 317).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @transcripts Path.expand("replay/transcripts", __DIR__)
  @merge Path.join(@transcripts, "26_11_16_46_items-merge-buyback-refusals.txt")

  # RouN: the storage keeper Raina (5231, 7416, mob id 108)
  @raina %{login_x: 5231, login_y: 7450}

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    :ok
  end

  # -- helpers

  # the payload of a server packet of a transcript, by file line (1-based)
  defp captured(line, opcode) do
    [_time, _conn, "S", ^opcode, hex | _rest] =
      @merge |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    Base.decode16!(hex, case: :lower)
  end

  # a 0x3C08 of the capture with its stray last byte (P02-B17) set to 0
  defp page(line) do
    payload = captured(line, "0x3C08")
    <<0x08, 0x3C>> <> binary_part(payload, 0, byte_size(payload) - 1) <> <<0>>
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

  defp raina do
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")

    map
    |> :sys.get_state()
    |> Map.fetch!(:npcs)
    |> Enum.find(&(&1.row.mob_name == "RouStoreRaina"))
    |> Map.fetch!(:handle)
  end

  defp seed(owner, box, slot, item_id, lot, attr \\ nil),
    do: Factory.item_instance(%{owner: owner, box: box, slot: slot, item_id: item_id, lot: lot, attr: attr})

  # the character in the world with its cen
  defp player!(account, name, money, seeds \\ fn _c -> :ok end, admin \\ 0) do
    c = TestDriver.account(account, name, Map.merge(@raina, %{money: money, admin_level: admin}))
    seeds.(c)
    {c, in_world(endpoints(), account, name, [])}
  end

  # Raina's menu `0x201C {108}`, then the answer `0x201D {1}`; the bodies of the answer: four 0x3C08
  defp open!(zone) do
    {[<<0x1C, 0x20, 0x6C, 0x00>>], zone} = zone |> send!(<<0x0A, 0x20, raina()::little-16>>) |> bodies!()
    zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
  end

  defp reloc(zone, from, to), do: zone |> send!(<<0x0B, 0x30, from::little-16, to::little-16>>) |> bodies!()

  # -- tests

  test "the storage opens as captured: the four pages of capture 46" do
    # the cells 0 to 3 of the account storage and 1000 cen in it (file lines 597 to 600)
    [_time, _conn, "S", "0x3C08", page0] =
      @merge |> File.read!() |> String.split("\n") |> Enum.at(597) |> String.split(" ")

    <<_head::binary-12, rest::binary>> = Base.decode16!(page0, case: :lower)
    {records, _stray} = Replay.Items.records(rest, 4)

    {c, p} =
      player!("storage", "Stor1", 5, fn c ->
        for r <- records,
            do: seed({:account, c.account_id}, 6, r.slot, r.item_id, if(r.slot == 3, do: 20, else: 1), r.attr)

        Factory.put_storage_cen(c.account_id, 1000)
      end)

    {bodies, zone} = open!(p.zone)
    assert bodies == [page(598), page(599), page(600), page(597)]
    assert Factory.storage_cen(c.account_id) == 1000

    leave!([%{p | zone: zone}])
  end

  test "a deposit as captured (file lines 198 to 200)" do
    {c, p} = player!("storage", "Stor1", 1000)
    {_bodies, zone} = open!(p.zone)

    {bodies, zone} = zone |> send!(<<0x1C, 0x30>> <> Base.decode16!("e803000000000000", case: :lower)) |> bodies!()
    assert bodies == [<<0x33, 0x10>> <> captured(199, "0x1033"), <<0x1D, 0x30>> <> captured(200, "0x301D")]
    assert {Factory.cen(c.id), Factory.storage_cen(c.account_id)} == {0, 1000}

    leave!([%{p | zone: zone}])
  end

  test "a withdrawal as captured (file lines 841 to 843)" do
    {c, p} = player!("storage", "Stor1", 0, &Factory.put_storage_cen(&1.account_id, 90_407))
    {_bodies, zone} = open!(p.zone)

    {bodies, zone} = zone |> send!(<<0x1E, 0x30>> <> Base.decode16!("2761010000000000")) |> bodies!()
    assert bodies == [<<0x33, 0x10>> <> captured(842, "0x1033"), <<0x1F, 0x30>> <> captured(843, "0x301F")]
    assert {Factory.cen(c.id), Factory.storage_cen(c.account_id)} == {90_407, 0}

    # nothing left: 0xF83 with the full layout (Z04-B8 fixed)
    {bodies, zone} = zone |> send!(<<0x1E, 0x30, 5, 0, 0, 0, 0, 0, 0, 0>>) |> bodies!()
    assert bodies == [<<0x1F, 0x30, 0::64, 0x83, 0x0F>>]

    leave!([%{p | zone: zone}])
  end

  test "a request with the storage closed: 0xF82 with balance 0" do
    {_c, p} = player!("storage", "Stor1", 100)
    {bodies, zone} = p.zone |> send!(<<0x1C, 0x30, 5, 0, 0, 0, 0, 0, 0, 0>>) |> bodies!()
    assert bodies == [<<0x1D, 0x30, 0::64, 0x82, 0x0F>>]
    leave!([%{p | zone: zone}])
  end

  test "0x304D is accepted without an answer; after 0x200B a move naming box 6 is 0x246" do
    {c, p} = player!("storage", "Stor1", 0, &seed({:character, &1.id}, 9, 0, 3500, 12))
    {_bodies, zone} = open!(p.zone)

    {[], zone} = zone |> send!(<<0x0B, 0x20>>) |> send!(<<0x4D, 0x30>>) |> bodies!()
    {bodies, zone} = reloc(zone, 0x2400, 0x1803)
    assert bodies == [<<0x0C, 0x30, 0x46, 0x02>>]
    assert Factory.item_instances({:character, c.id}) == [{9, 0, 3500, 12}]

    leave!([%{p | zone: zone}])
  end

  # capture 53: the storage 3203 x 20 in cell 3, the inventory 3203 x 40 in cell 1 and the other cells but `free` full.
  # The stack in cell 1 is made after the map login (the captured &makeitem, file lines 162 and 163): the map login
  # removes a KQ item.
  defp capture53!(free) do
    fill = for slot <- 0..47, slot != 1, slot not in free, do: {slot, 751, 1}

    {c, p} =
      player!(
        "storage",
        "Stor1",
        0,
        fn c ->
          for {slot, item, lot} <- fill, do: seed({:character, c.id}, 9, slot, item, lot)
          seed({:account, c.account_id}, 6, 3, 3203, 20)
        end,
        100
      )

    makeitem =
      <<0x01, 0x20>> <> Base.decode16!("001b266d616b656974656d20515f4870506f74696f6e3130202d6c3430", case: :lower)

    {bodies, zone} = p.zone |> send!(makeitem) |> bodies!()
    assert bodies == [<<0x01, 0x30>> <> Base.decode16!("01240124830c28", case: :lower)]
    {c, %{p | zone: zone}}
  end

  test "capture 53: closed 0x246, then a full inventory 0x20A" do
    {c, p} = capture53!([])

    # file lines 166 to 167
    {bodies, zone} = reloc(p.zone, 0x1803, 0x2400)
    assert bodies == [<<0x0C, 0x30, 0x46, 0x02>>]

    {_bodies, zone} = open!(zone)
    # file lines 299 to 300: the stack onto the stack in inventory slot 1
    {bodies, zone} = reloc(zone, 0x1803, 0x2401)
    assert bodies == [<<0x0C, 0x30, 0x0A, 0x02>>]
    assert Factory.item_instances({:account, c.account_id}) == [{6, 3, 3203, 20}]

    leave!([%{p | zone: zone}])
  end

  test "capture 53: the stack moves to the first free cell" do
    {c, p} = capture53!([5])
    {_bodies, zone} = open!(p.zone)

    # file lines 314 to 317
    {bodies, zone} = reloc(zone, 0x1803, 0x2401)

    assert bodies == [
             <<0x01, 0x30, 0x05, 0x24, 0x03, 0x18, 0xFF, 0xFF>>,
             <<0x01, 0x30, 0x03, 0x18, 0x05, 0x24, 0x83, 0x0C, 0x14>>,
             <<0x0C, 0x30, 0x41, 0x02>>
           ]

    assert Factory.item_instances({:account, c.account_id}) == []
    assert {9, 5, 3203, 20} in Factory.item_instances({:character, c.id})
    leave!([%{p | zone: zone}])
  end

  test "a second character of the account sees the cen and the item the first one put in" do
    {first, p1} = player!("storage", "Stor1", 700, &seed({:character, &1.id}, 9, 0, 3500, 12))
    second = Factory.character(first.account_id, %{name: "Stor2", slot: 1, login_x: 5231, login_y: 7450, money: 0})

    {_bodies, zone} = open!(p1.zone)
    {bodies, zone} = zone |> send!(<<0x1C, 0x30, 200, 0, 0, 0, 0, 0, 0, 0>>) |> bodies!()
    assert [<<0x33, 0x10, _::binary>>, <<0x1D, 0x30, 200, 0, 0, 0, 0, 0, 0, 0, 0x80, 0x0F>>] = bodies
    {_bodies, zone} = reloc(zone, 0x2400, 0x1805)
    leave!([%{p1 | zone: zone}])

    p2 = in_world(endpoints(), "storage", "Stor2", slot: 1)
    {bodies, zone} = open!(p2.zone)

    assert [<<0x08, 0x3C, 200, 0, 0, 0, 0, 0, 0, 0, 0x10, 0, 0, 1, _::binary>> = page0 | rest] = bodies
    assert byte_size(page0) == 2 + 12 + 6 + 1
    assert page0 =~ <<0x05, 0x05, 0x18, 0xAC, 0x0D, 0x0C>>
    assert length(rest) == 3
    assert Factory.storage_cen(first.account_id) == 200
    assert second.slot == 1
    leave!([%{p2 | zone: zone}])
  end
end
