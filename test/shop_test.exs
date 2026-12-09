defmodule ShopTest do
  # End-to-end over real sockets: buying and selling at the open merchant (docs/technical/flows/shop.md). Players from
  # the test driver; the requests and answers are the captured bytes of 26_11_15_buy-equip-storage-sell (file lines
  # 138 to 143 and 357 to 366, capture-validation §7.6.1), 26_11_15_21_items-drop-split-storage-use-shop (file lines
  # 3316 to 3320, §20.2) and 26_11_15_21b_purchase-attr-write-fail (file lines 149 to 153, §21.1).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @transcripts Path.expand("replay/transcripts", __DIR__)
  @shop Path.join(@transcripts, "26_11_15_buy-equip-storage-sell.txt")
  @split Path.join(@transcripts, "26_11_15_21_items-drop-split-storage-use-shop.txt")

  # RouN: Blacksmith James (5645, 8824, mob id 28) is within 1000 units of the point
  @smiths %{login_x: 5680, login_y: 8680}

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

  # a captured 0x305C with the stale bytes behind the attribute zeroed (P02-B16): 105 bytes
  defp zeroed(payload) do
    used = Replay.Items.sell_tail(payload)
    binary_part(payload, 0, used) <> <<0::size((105 - used) * 8)>>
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

  # the character with its cen and the seeded inventory cells {slot, item, lot}, in the world
  defp player!(money, seeds) do
    c = TestDriver.account("shop", "Shop1", Map.merge(@smiths, %{money: money}))

    for {slot, item_id, lot} <- seeds do
      :stored =
        Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    {c.id, in_world(endpoints(), "shop", "Shop1", [])}
  end

  # James's menu and his weapon window
  defp open_james!(zone) do
    {[<<0x1C, 0x20, 0x1C, 0x00>>], zone} = zone |> click(npc_handle("RouSmithJames")) |> bodies!()
    {[<<0x09, 0x3C, _::binary>>], zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
    zone
  end

  defp rename_back do
    repo = Persistence.Repo.active()

    if match?({:ok, _}, repo.query("SELECT 1 FROM game_log_off")),
      do: repo.query!("ALTER TABLE game_log_off RENAME TO game_log")
  end

  # -- tests

  test "buy and sell as captured" do
    {id, p} = player!(99_440, [{0, 3500, 50}, {1, 3000, 1}, {2, 3001, 1}, {3, 3500, 50}, {4, 3500, 50}, {5, 3500, 50}])
    zone = open_james!(p.zone)

    {bodies, zone} = zone |> send!(<<0x03, 0x30>> <> Base.decode16!("EF0201000000")) |> bodies!()
    <<loc_and_id::binary-6, attr::binary>> = captured(@shop, 142, "0x3001")
    assert loc_and_id == <<0x06, 0x24, 0x06, 0x24, 0xEF, 0x02>>

    # the captured 0x106F and 0xBC04 of file lines 140 and 141 are not sent
    assert bodies == [
             <<0x33, 0x10>> <> captured(@shop, 139, "0x1033"),
             <<0x01, 0x30>> <> loc_and_id <> Replay.Items.without_stale(751, attr),
             <<0x04, 0x30, 0x01, 0x02>>
           ]

    # the captured 0x305C of file lines 360 and 365, with the zero tail
    {bodies, zone} = zone |> send!(<<0x06, 0x30>> <> Base.decode16!("0101000000")) |> bodies!()

    assert bodies == [
             <<0x33, 0x10>> <> captured(@shop, 358, "0x1033"),
             <<0x01, 0x30>> <> captured(@shop, 359, "0x3001"),
             <<0x5C, 0x30>> <> zeroed(captured(@shop, 360, "0x305C")),
             <<0x05, 0x30, 0x81, 0x03>>
           ]

    {bodies, zone} = zone |> send!(<<0x06, 0x30>> <> Base.decode16!("0201000000")) |> bodies!()

    assert bodies == [
             <<0x33, 0x10>> <> captured(@shop, 363, "0x1033"),
             <<0x01, 0x30>> <> captured(@shop, 364, "0x3001"),
             <<0x5C, 0x30>> <> zeroed(captured(@shop, 365, "0x305C")),
             <<0x05, 0x30, 0x81, 0x03>>
           ]

    assert Factory.cen(id) == 99_378

    assert Factory.item_instances({:character, id}) ==
             [{9, 0, 3500, 50}, {9, 3, 3500, 50}, {9, 4, 3500, 50}, {9, 5, 3500, 50}, {9, 6, 751, 1}]

    leave!([%{p | zone: zone}])
  end

  test "a partial sale as captured" do
    {id, p} = player!(299_378, [{0, 3500, 8}, {1, 3500, 4}])
    zone = open_james!(p.zone)

    {bodies, zone} = zone |> send!(<<0x06, 0x30>> <> Base.decode16!("0101000000")) |> bodies!()

    assert bodies == [
             <<0x33, 0x10>> <> captured(@split, 3317, "0x1033"),
             <<0x01, 0x30>> <> captured(@split, 3318, "0x3001"),
             <<0x5C, 0x30>> <> zeroed(captured(@split, 3319, "0x305C")),
             <<0x05, 0x30, 0x81, 0x03>>
           ]

    assert captured(@split, 3318, "0x3001") == Base.decode16!("01240124ac0d03", case: :lower)
    assert Factory.cen(id) == 299_384
    assert Factory.item_instances({:character, id}) == [{9, 0, 3500, 8}, {9, 1, 3500, 3}]
    leave!([%{p | zone: zone}])
  end

  test "scenario 21b: a purchase the database cannot write answers 0x3004 {0x206} twice, the connection stays" do
    {id, p} = player!(1000, [])
    zone = open_james!(p.zone)
    Persistence.Repo.active().query!("ALTER TABLE game_log RENAME TO game_log_off")
    buy = <<0x03, 0x30>> <> Base.decode16!("000001000000")

    log =
      TestLog.capture(fn ->
        {[<<0x04, 0x30, 0x06, 0x02>>], zone} = zone |> send!(buy) |> bodies!()
        {[<<0x04, 0x30, 0x06, 0x02>>], zone} = zone |> send!(buy) |> bodies!()
        send(self(), {:zone, zone})
      end)

    assert_received {:zone, zone}

    rename_back()

    assert [_, _] =
             Regex.scan(~r/\[error\] Zone: purchase failed: character #{id}, item 0, database failure, peer /, log)

    assert [_, _] = Regex.scan(~r/\[error\] Persistence: the database failed in buy_item/, log)
    refute log =~ "connection closed"
    assert Factory.cen(id) == 1000
    assert Factory.item_instances({:character, id}) == []

    # the connection is open and its item state intact
    {bodies, zone} = zone |> send!(buy) |> bodies!()

    assert [
             <<0x33, 0x10, 987::little-64>>,
             <<0x01, 0x30, 0x00, 0x24, 0x00, 0x24, 0x00, 0x00, _::binary>>,
             <<0x04, 0x30, 0x01, 0x02>>
           ] =
             bodies

    leave!([%{p | zone: zone}])
  end

  test "a sale without an open merchant answers 0x3005 {0x382} (Z04-B1)" do
    {_id, p} = player!(1000, [{0, 3500, 8}])
    {bodies, zone} = p.zone |> send!(<<0x06, 0x30>> <> Base.decode16!("0001000000")) |> bodies!()
    assert bodies == [<<0x05, 0x30, 0x82, 0x03>>]
    leave!([%{p | zone: zone}])
  end
end
