defmodule ArrangeTest do
  # End-to-end over real sockets: the auto-arrange 0x304A (docs/technical/flows/auto-arrange.md). Players from the
  # test driver. The bytes are those of scenario 55 of capture-validation §30.2 / §30.3 (transcript 53, file lines 732
  # to 747, 839 and 850); the tests are hand-written until the replay of scenario 53 exists.
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @s53 Path.expand("replay/transcripts/26_12_04_53_items-bound-storage-arrange-equip-briefs.txt", __DIR__)

  @drop_req <<0x07, 0x30>> <> Base.decode16!("0424010000004c1c0000fa220000", case: :lower)
  @item_ops [0x304B, 0x3001, 0x300C, 0x3C01]

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    :ok
  end

  # -- helpers

  defp lines(file), do: file |> File.read!() |> String.split("\n")

  # the body of a server packet of the transcript, by file line (1-based): opcode and payload
  defp captured(line) do
    [_time, _conn, "S", "0x" <> opcode, hex | _rest] = @s53 |> lines() |> Enum.at(line - 1) |> String.split(" ")
    <<String.to_integer(opcode, 16)::little-16, Base.decode16!(hex, case: :lower)::binary>>
  end

  # the same, the stale bytes of a weapon's title normalised
  defp captured_normalised(line) do
    <<opcode::binary-size(2), location::binary-size(4), item_id::little-16, attr::binary>> = captured(line)
    opcode <> location <> <<item_id::little-16>> <> Replay.Items.without_stale(item_id, attr)
  end

  defp attr(line) do
    <<_opcode::binary-size(2), _location::binary-size(4), _item_id::little-16, attr::binary>> = captured(line)
    attr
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

  # the bodies of the arrange and of the item moves (and a menu) the server sent before the answer of a heartbeat
  defp bodies!(client) do
    client = send!(client, <<0x04, 0x08>>)
    {bodies, client} = until!(client, 0x0805)
    {Enum.filter(bodies, &(op(&1) in @item_ops)), client}
  end

  defp player!(seeds) do
    c = TestDriver.account("arrange", "Arranger")

    for {slot, item_id, lot, attr} <- seeds do
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: attr})
    end

    {c, in_world(endpoints(), "arrange", "Arranger", [])}
  end

  defp cells(c), do: Factory.item_instances({:character, c.id})

  # -- tests

  test "scenario 55 (file lines 732 to 747), then at once again: 0x30A9 (line 850)" do
    seeds = [
      {0, 3500, 7, nil},
      {1, 352, 1, attr(736)},
      {2, 0, 1, attr(739)},
      {3, 200, 1, nil},
      {4, 3500, 12, nil},
      {5, 250, 1, attr(737)},
      {6, 0, 1, attr(739)}
    ]

    {c, p} = player!(seeds)

    {bodies, zone} = p.zone |> send!(<<0x4A, 0x30>>) |> bodies!()

    assert bodies ==
             Enum.map(732..747, fn n -> if n in [736, 737, 740], do: captured_normalised(n), else: captured(n) end)

    assert cells(c) == [{9, 0, 3500, 19}, {9, 1, 250, 1}, {9, 2, 352, 1}, {9, 3, 200, 1}, {9, 4, 0, 1}, {9, 5, 0, 1}]

    {bodies, zone} = zone |> send!(<<0x4A, 0x30>>) |> bodies!()
    assert bodies == [captured(850)]

    leave!([%{p | zone: zone}])
  end

  test "a sorted inventory gets 0x30A8 alone (line 839)" do
    {c, p} = player!([{0, 3500, 10, nil}])

    {bodies, zone} = p.zone |> send!(<<0x4A, 0x30>>) |> bodies!()
    assert bodies == [captured(839)]
    assert cells(c) == [{9, 0, 3500, 10}]

    leave!([%{p | zone: zone}])
  end

  # the code 0x30AA is that of Z31 §11.5; this refusal is not captured
  test "a server menu open answers 0x30AA" do
    {c, p} = player_at_the_drop_spot!()

    {bodies, zone} = p.zone |> send!(@drop_req) |> bodies!()
    assert Enum.any?(bodies, &(op(&1) == 0x3C01))

    {bodies, zone} = zone |> send!(<<0x4A, 0x30>>) |> bodies!()
    assert bodies == [<<0x4B, 0x30, 0xAA, 0x30>>]
    assert cells(c) == [{9, 4, 0, 1}, {9, 5, 3500, 10}]

    leave!([%{p | zone: zone}])
  end

  defp player_at_the_drop_spot! do
    {:ok, id} = Persistence.create_account("arrange", "pw")

    c =
      Factory.character(id, %{
        slot: 0,
        name: "Arranger",
        login_map: "RouN",
        login_x: 7238,
        login_y: 8952,
        hp: 52,
        sp: 10
      })

    for {slot, item_id, lot} <- [{4, 0, 1}, {5, 3500, 10}] do
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    {c, in_world(endpoints(), "arrange", "Arranger", [])}
  end
end
