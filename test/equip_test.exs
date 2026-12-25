defmodule EquipTest do
  # End-to-end over real sockets: equip 0x300F, ring equip 0x3010 and unequip 0x3012 with a second client in sight
  # (docs/technical/flows/equipment.md). Players from the test driver; the expected bytes are the captured ones of
  # scenario 53 (transcript 26_12_04_53_items-bound-storage-arrange-equip-briefs, capture-validation §31.6), by file
  # line. The wearer's bodies are the captured ones with the stale bytes behind a weapon's title zeroed
  # (`Replay.Items.without_stale/2`); the briefs of the watcher are the captured ones with the handle of the wearer
  # and, for 0x1C05, the slot written (Z18-B10 fixed: the capture shows 0xFF / 0).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  alias Proto.Packets.BriefinfoCharacterCmd

  @moduletag capture_log: true

  @t53 Path.expand("replay/transcripts/26_12_04_53_items-bound-storage-arrange-equip-briefs.txt", __DIR__)

  @sword 250
  @axe 352
  @shield 200

  # the item parts of the capture: the attribute of the sword (file line 4683), the shield (4697), the axe (4740)
  @sword_line 4683
  @shield_line 4697
  @axe_line 4740

  @wearer_opcodes [0x3001, 0x3002, 0x3011, 0x3013, 0x1C02, 0x1C03, 0x1C04, 0x1C05]
  @brief_opcodes [0x1C02, 0x1C03, 0x1C04, 0x1C05]

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    # a Zone connection of the previous test saves while it ends
    :ok = TestSessions.empty_accounts()
    :ok
  end

  # -- helpers

  # the body (opcode and payload) of a server packet of the transcript, by file line (1-based)
  defp captured(line) do
    [_time, _conn, "S", "0x" <> opcode, hex | _rest] =
      @t53 |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    payload = if hex == "-", do: <<>>, else: Base.decode16!(hex, case: :lower)
    <<String.to_integer(opcode, 16)::little-16, payload::binary>>
  end

  # the stored attribute of the item of a captured 0x3002 (exchange::16, location::8, item_id::16, attr)
  defp attr_of(line) do
    <<0x02, 0x30, _exchange::16, _location, id::little-16, attr::binary>> = captured(line)
    {id, Replay.Items.without_stale(id, attr)}
  end

  # a captured body of the wearer without the stale bytes of a weapon's title
  defp wearer_body(line) do
    case captured(line) do
      <<0x02, 0x30, head::binary-size(3), id::little-16, attr::binary>> when id != 0xFFFF ->
        <<0x02, 0x30, head::binary, id::little-16, Replay.Items.without_stale(id, attr)::binary>>

      <<0x01, 0x30, head::binary-size(4), id::little-16, attr::binary>> when id != 0xFFFF ->
        <<0x01, 0x30, head::binary, id::little-16, Replay.Items.without_stale(id, attr)::binary>>

      body ->
        body
    end
  end

  # a captured brief of the watcher: the handle of the wearer, the slot written into 0x1C05
  defp brief_body(line, handle, slot) do
    case captured(line) do
      <<0x05, 0x1C, 0x47, 0x1F, item::binary-size(2), upgrade, _slot, rest::binary>> ->
        <<0x05, 0x1C, handle::little-16, item::binary, upgrade, slot, rest::binary>>

      <<opcode::binary-size(2), 0x47, 0x1F, rest::binary>> ->
        <<opcode::binary, handle::little-16, rest::binary>>
    end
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

  # the bodies of the opcodes the server sent before the answer of a heartbeat
  defp bodies!(client, opcodes) do
    client = send!(client, <<0x04, 0x08>>)
    {bodies, client} = until!(client, 0x0805)
    {Enum.filter(bodies, &(op(&1) in opcodes)), client}
  end

  # the wearer: a class 3 level 40 character with the three items of scenario 53 in the inventory; and a watcher in
  # sight at the start point
  defp two! do
    a_character = TestDriver.account("equipa", "EquipA", %{class: 3, level: 40})

    # slot 0 is taken, as in the capture: the piece that comes off goes to slot 1
    :stored =
      Factory.item_instance(%{owner: {:character, a_character.id}, box: 9, slot: 0, item_id: 3500, lot: 1, attr: nil})

    for {slot, line} <- [{1, @sword_line}, {2, @axe_line}, {3, @shield_line}] do
      {id, attr} = attr_of(line)

      :stored =
        Factory.item_instance(%{
          owner: {:character, a_character.id},
          box: 9,
          slot: slot,
          item_id: id,
          lot: 1,
          attr: attr
        })
    end

    a = in_world(endpoints(), "equipa", "EquipA", [])
    b = in_world(endpoints(), "equipb", "EquipB", create: %{})
    {_, a_zone} = bodies!(a.zone, [])
    {_, b_zone} = bodies!(b.zone, [])
    {a_character, %{a | zone: a_zone}, %{b | zone: b_zone}}
  end

  # one request of the wearer: the wearer's bodies and the watcher's briefs
  defp step({a, b}, request, a_lines, b_expected) do
    a_zone = send!(a.zone, request)
    {a_bodies, a_zone} = bodies!(a_zone, @wearer_opcodes)
    {b_bodies, b_zone} = bodies!(b.zone, @wearer_opcodes)

    assert a_bodies == Enum.map(a_lines, &wearer_body/1)
    assert b_bodies == b_expected
    refute Enum.any?(a_bodies, &(op(&1) in @brief_opcodes))
    {%{a | zone: a_zone}, %{b | zone: b_zone}}
  end

  # the brief of a player in the 0x1C07 of a newcomer's map entry
  defp brief_of(newcomer, handle) do
    chars =
      for body <- newcomer.second,
          op(body) == 0x1C07,
          {:ok, %BriefinfoCharacterCmd{chars: cs}} = Proto.decode(body),
          x <- cs,
          do: x

    Enum.find(chars, &(&1.handle == handle))
  end

  defp cells(c), do: Factory.item_instances({:character, c.id})

  # -- tests

  test "equip, unequip and the two-hander: the wearer's bodies and the briefs of the watcher (§31.6)" do
    {c, a, b} = two!()
    h = a.handle

    # the sword into slot 12 (0x1C05 weapon), the shield into slot 10 (0x1C03), the shield off (0x1C04) and on again
    players =
      {a, b}
      |> step(<<0x0F, 0x30, 1>>, [4683, 4684, 4685], [brief_body(4687, h, 12)])
      |> step(<<0x0F, 0x30, 3>>, [4697, 4698, 4699], [brief_body(4701, h, 10)])
      |> step(<<0x12, 0x30, 10, 1>>, [4705, 4706, 4707], [brief_body(4709, h, 10)])
      |> step(<<0x0F, 0x30, 1>>, [4715, 4716, 4717], [brief_body(4719, h, 10)])

    assert cells(c) == [{8, 10, @shield, 1}, {8, 12, @sword, 1}, {9, 0, 3500, 1}, {9, 2, @axe, 1}]

    # the two-hander takes the shield and the sword off: 0x1C04 for the shield, then 0x1C05
    players =
      step(
        players,
        <<0x0F, 0x30, 2>>,
        [4738, 4739, 4740, 4741, 4742],
        [brief_body(4744, h, 10), brief_body(4745, h, 12)]
      )

    assert cells(c) == [{8, 12, @axe, 1}, {9, 0, 3500, 1}, {9, 1, @shield, 1}, {9, 2, @sword, 1}]

    {a, b} = step(players, <<0x12, 0x30, 12, 3>>, [4767, 4768, 4769], [brief_body(4771, h, 12)])
    assert cells(c) == [{9, 0, 3500, 1}, {9, 1, @shield, 1}, {9, 2, @sword, 1}, {9, 3, @axe, 1}]

    leave!([a, b])
  end

  test "a newcomer sees the look of the wearer in 0x1C07" do
    {_c, a, b} = two!()
    {_bodies, a_zone} = a.zone |> send!(<<0x0F, 0x30, 1>>) |> bodies!(@wearer_opcodes)
    {_bodies, a_zone} = a_zone |> send!(<<0x0F, 0x30, 3>>) |> bodies!(@wearer_opcodes)
    {_bodies, b_zone} = bodies!(b.zone, @wearer_opcodes)

    c = in_world(endpoints(), "equipc", "EquipC", create: %{})

    assert %{equip: equip} = brief_of(c, a.handle)
    look = Map.new(Enum.zip(Persistence.Equipment.look_slots(), equip))
    assert look[12] == @sword
    assert look[10] == @shield
    assert Enum.count(equip, &(&1 != 0xFFFF)) == 2

    leave!([%{a | zone: a_zone}, %{b | zone: b_zone}, c])
  end

  # Z05-B13 fixed (issue 256): the original runs its login initialiser after an equip, so the newcomer of scenario 55
  # sees the direction of the login data (90) and no emote
  test "a newcomer sees the direction and the emote state the wearer had before the equip" do
    {_c, a, b} = two!()
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    %{x: x, y: y, dir: 90} = :sys.get_state(map).players[a.handle]

    # 50 units along x: direction 45; then emote 23, frozen at frame 300
    run = <<0x19, 0x20, x::little-32, y::little-32, x + 50::little-32, y::little-32>>
    {[], a_zone} = a.zone |> send!(run) |> bodies!(@wearer_opcodes)
    {[_emote], a_zone} = a_zone |> send!(<<0x20, 0x20, 23>>) |> bodies!([0x2021])
    {[_stop], a_zone} = a_zone |> send!(<<0x22, 0x20, 23, 300::little-16>>) |> bodies!([0x2023])

    for slot <- [1, 3], reduce: a_zone do
      zone ->
        {bodies, zone} = zone |> send!(<<0x0F, 0x30, slot>>) |> bodies!([0x3011])
        assert bodies == [<<0x11, 0x30, 0x81, 0x02>>]
        zone
    end

    c = in_world(endpoints(), "equipc", "EquipC", create: %{})
    brief = brief_of(c, a.handle)
    assert %{dir: 45, emoticon_id: 23, emoticon_frame: 300} = brief
    assert @sword in brief.equip and @shield in brief.equip

    leave!([a, b, c])
  end

  test "a refusal keeps the connection open, and a valid equip works after it" do
    {c, a, b} = two!()

    {bodies, zone} = a.zone |> send!(<<0x0F, 0x30, 5>>) |> bodies!(@wearer_opcodes)
    assert bodies == [<<0x11, 0x30, 0x83, 0x02>>]

    {bodies, zone} = zone |> send!(<<0x12, 0x30, 12, 0>>) |> bodies!(@wearer_opcodes)
    assert bodies == [<<0x13, 0x30, 0xC4, 0x02>>]

    {bodies, zone} = zone |> send!(<<0x0F, 0x30, 1>>) |> bodies!(@wearer_opcodes)
    assert List.last(bodies) == <<0x11, 0x30, 0x81, 0x02>>
    assert cells(c) == [{8, 12, @sword, 1}, {9, 0, 3500, 1}, {9, 2, @axe, 1}, {9, 3, @shield, 1}]

    leave!([%{a | zone: zone}, b])
  end

  test "0x3050 gets no answer, one debug line, and the connection stays open" do
    {_c, a, b} = two!()

    log =
      TestLog.capture(fn ->
        {bodies, zone} = a.zone |> send!(<<0x50, 0x30, 1, 25>>) |> bodies!(@wearer_opcodes)
        assert bodies == []
        Process.put(:zone, zone)
      end)

    assert [_] = Regex.scan(~r/\[debug\] Zone: dropped a known but unbuilt packet 0x3050, peer 127\.0\.0\.1:/, log)

    {bodies, zone} = Process.get(:zone) |> send!(<<0x0F, 0x30, 1>>) |> bodies!(@wearer_opcodes)
    assert List.last(bodies) == <<0x11, 0x30, 0x81, 0x02>>

    leave!([%{a | zone: zone}, b])
  end

  test "a 0x300F of the wrong length gets no answer and the connection stays open" do
    {_c, a, b} = two!()

    {bodies, zone} = a.zone |> send!(<<0x0F, 0x30>>) |> bodies!(@wearer_opcodes)
    assert bodies == []

    {bodies, zone} = zone |> send!(<<0x0F, 0x30, 1>>) |> bodies!(@wearer_opcodes)
    assert List.last(bodies) == <<0x11, 0x30, 0x81, 0x02>>

    leave!([%{a | zone: zone}, b])
  end
end
