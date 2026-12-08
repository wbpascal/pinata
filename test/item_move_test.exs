defmodule ItemMoveTest do
  # End-to-end over real sockets: the item moves 0x300B and 0x300D (docs/technical/flows/item-move.md). Players from
  # the test driver; the expected payloads are the captured ones of scenario 21 (26_11_15_21_items-drop-split-
  # storage-use-shop, capture-validation §19.3) and scenario 46 (26_11_16_46_items-merge-buyback-refusals, §26.2).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @s21 Path.expand("replay/transcripts/26_11_15_21_items-drop-split-storage-use-shop.txt", __DIR__)
  @s46 Path.expand("replay/transcripts/26_11_16_46_items-merge-buyback-refusals.txt", __DIR__)

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    :ok
  end

  # -- helpers

  # the body of a server packet of the transcript, by file line (1-based): opcode and payload
  defp captured(transcript, line) do
    [_time, _conn, "S", "0x" <> opcode, hex | _rest] =
      transcript |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    payload = if hex == "-", do: <<>>, else: Base.decode16!(hex, case: :lower)
    <<String.to_integer(opcode, 16)::little-16, payload::binary>>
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

  # the item bodies (0x3001, 0x300C, 0x300E) the server sent before the answer of a heartbeat
  defp bodies!(client) do
    client = send!(client, <<0x04, 0x08>>)
    {bodies, client} = until!(client, 0x0805)
    {Enum.filter(bodies, &(op(&1) in [0x3001, 0x300C, 0x300E])), client}
  end

  defp player!(seeds) do
    c = TestDriver.account("move", "Mover")

    for {slot, item_id, lot} <- seeds do
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    {c, in_world(endpoints(), "move", "Mover", [])}
  end

  defp cells(c), do: Factory.item_instances({:character, c.id})

  # -- tests

  test "split, then merge back (scenario 21, file lines 874 to 883)" do
    {c, p} = player!([{0, 3500, 10}])

    {bodies, zone} = p.zone |> send!(<<0x0D, 0x30, 0x00, 0x24, 0x09, 0x24, 4::little-32>>) |> bodies!()
    assert bodies == Enum.map([875, 876, 877], &captured(@s21, &1))
    assert cells(c) == [{9, 0, 3500, 6}, {9, 9, 3500, 4}]

    {bodies, zone} = zone |> send!(<<0x0B, 0x30, 0x09, 0x24, 0x00, 0x24>>) |> bodies!()
    assert bodies == Enum.map([881, 882, 883], &captured(@s21, &1))
    assert cells(c) == [{9, 0, 3500, 10}]

    leave!([%{p | zone: zone}])
  end

  test "split-and-merge, then exchange (scenario 46, file lines 167 to 179)" do
    {c, p} = player!([{0, 3500, 40}, {1, 3500, 30}])

    {bodies, zone} = p.zone |> send!(<<0x0B, 0x30, 0x01, 0x24, 0x00, 0x24>>) |> bodies!()
    assert bodies == Enum.map([168, 169, 170], &captured(@s46, &1))

    {bodies, zone} = zone |> send!(<<0x0B, 0x30, 0x01, 0x24, 0x00, 0x24>>) |> bodies!()
    assert bodies == Enum.map([177, 178, 179], &captured(@s46, &1))
    assert cells(c) == [{9, 0, 3500, 20}, {9, 1, 3500, 50}]

    leave!([%{p | zone: zone}])
  end

  # §21.3 captured lot 50 at MaxLot 49 (record 1b24 ac0d 32); the repository data has MaxLot 50, so the test uses 60.
  test "scenario 21d: a stack over MaxLot is sent at the map login as it is and never repaired" do
    {c, p} = player!([{27, 3500, 60}])

    assert [box9] = Enum.filter(p.first, &match?(<<0x47, 0x10, _count, 9, _flag, _::binary>>, &1))
    assert :binary.match(box9, <<5, 0x1B, 0x24, 0xAC, 0x0D, 60>>) != :nomatch
    refute Enum.any?(p.first ++ p.second, &(op(&1) == 0x3001))

    {bodies, zone} = bodies!(p.zone)
    assert bodies == []
    assert cells(c) == [{9, 27, 3500, 60}]

    leave!([%{p | zone: zone}])
  end

  test "a refusal keeps the connection open" do
    {c, p} = player!([{0, 3500, 10}])

    {bodies, zone} = p.zone |> send!(<<0x0B, 0x30, 0x00, 0x24, 0x03, 0x18>>) |> bodies!()
    assert bodies == [<<0x0C, 0x30, 0x46, 0x02>>]

    {bodies, zone} = zone |> send!(<<0x0D, 0x30, 0x00, 0x24, 0x09, 0x24, 4::little-32>>) |> bodies!()
    assert List.last(bodies) == <<0x0E, 0x30, 0x41, 0x04>>
    assert cells(c) == [{9, 0, 3500, 6}, {9, 9, 3500, 4}]

    leave!([%{p | zone: zone}])
  end

  test "a 0x300B of the wrong length gets no answer and the connection stays open" do
    {c, p} = player!([{0, 3500, 10}])

    {bodies, zone} = p.zone |> send!(<<0x0B, 0x30, 0x00, 0x24, 0x09>>) |> bodies!()
    assert bodies == []

    {bodies, zone} = zone |> send!(<<0x0B, 0x30, 0x00, 0x24, 0x01, 0x24>>) |> bodies!()
    assert List.last(bodies) == <<0x0C, 0x30, 0x41, 0x02>>
    assert cells(c) == [{9, 1, 3500, 10}]

    leave!([%{p | zone: zone}])
  end
end
