defmodule ItemUseTest do
  # End-to-end over real sockets: item use (docs/technical/flows/item-use.md). Players from the test driver; the
  # bytes are the captured payloads of 26_11_15_21_items-drop-split-storage-use-shop (capture-validation §19.6):
  # file lines 864/865 (full HP), 2321 to 2325 (a stack of 13), 2775 to 2780 (the last potion of slot 2).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  @transcript Path.expand("replay/transcripts/26_11_15_21_items-drop-split-storage-use-shop.txt", __DIR__)

  # BestLowHpPotion (HP up 250), the skill scroll TripleHit01, the worn ShortSword
  @potion 3500
  @scroll 4700
  @sword 250

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    :ok
  end

  # -- helpers

  # the payload of a packet of the transcript, by file line (1-based)
  defp captured(line, opcode) do
    [_time, _conn, _dir, ^opcode, hex | _rest] =
      @transcript |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    Base.decode16!(hex, case: :lower)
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

  # the bodies the server sent before the answer of a heartbeat, appears (0x1C08) and heartbeats left out
  defp bodies!(client) do
    client = send!(client, <<0x04, 0x08>>)
    {bodies, client} = until!(client, 0x0805)
    {bodies |> Enum.drop(-1) |> Enum.reject(&(op(&1) in [0x1C08, 0x0804])), client}
  end

  # a level-33 fighter with HP 633 and SP 738 and the items ({box, slot, item_id, lot}), in the world
  defp player!(items) do
    c = TestDriver.account("itemuse", "Use1", %{hp: 633, sp: 738, level: 33})

    for {box, slot, item_id, lot} <- items do
      :stored =
        Factory.item_instance(%{owner: {:character, c.id}, box: box, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    {c, in_world(endpoints(), "itemuse", "Use1", [])}
  end

  defp set_hp(p, hp) do
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    :sys.replace_state(map, &update_in(&1.players[p.handle].character, fn c -> %{c | hp: hp} end))
  end

  defp use_item(zone, slot, box), do: zone |> send!(<<0x15, 0x30, slot, box>>) |> bodies!()

  # -- tests

  test "a potion: 0x301A, 0x3016, 0x3001 and 0x240E as captured" do
    assert captured(2321, "0x3015") == <<0, 9>>
    {c, p} = player!([{9, 0, @potion, 13}])
    set_hp(p, 632)

    {[complete, ack, cell, hp], zone} = use_item(p.zone, 0, 9)
    assert complete == <<0x1A, 0x30>>
    assert ack == <<0x16, 0x30>> <> captured(2323, "0x3016")
    assert cell == <<0x01, 0x30>> <> captured(2324, "0x3001")
    # the capture's order 0x35 counts the HP changes of combat before it; here it is the first after the entry
    assert hp == <<0x0E, 0x24, 633::little-32, 2::little-16>>
    assert Factory.item_instances({:character, c.id}) == [{9, 0, @potion, 12}]
    leave!([%{p | zone: zone}])
  end

  test "full HP: 0x713 as captured, nothing consumed" do
    {c, p} = player!([{9, 0, @potion, 13}])
    {[ack], zone} = use_item(p.zone, 0, 9)
    assert ack == <<0x16, 0x30>> <> captured(865, "0x3016")
    assert Factory.item_instances({:character, c.id}) == [{9, 0, @potion, 13}]
    leave!([%{p | zone: zone}])
  end

  test "the cooldown: a second use at once answers 0x70D, the lot is unchanged by it" do
    {c, p} = player!([{9, 0, @potion, 13}])
    set_hp(p, 100)
    {[_, _, _, _], zone} = use_item(p.zone, 0, 9)
    {[ack], zone} = use_item(zone, 0, 9)
    assert ack == <<0x16, 0x30, 0x0D, 0x07, 0xAC, 0x0D, 9>>
    assert Factory.item_instances({:character, c.id}) == [{9, 0, @potion, 12}]
    leave!([%{p | zone: zone}])
  end

  test "the last potion of slot 2: 0x3016 and the emptied 0x3001 as captured" do
    assert captured(2775, "0x3015") == <<2, 9>>
    {c, p} = player!([{9, 2, @potion, 1}])
    set_hp(p, 400)
    {[<<0x1A, 0x30>>, ack, cell, <<0x0E, 0x24, _::binary>>], zone} = use_item(p.zone, 2, 9)
    assert ack == <<0x16, 0x30>> <> captured(2778, "0x3016")
    assert cell == <<0x01, 0x30>> <> captured(2779, "0x3001")
    assert Factory.item_instances({:character, c.id}) == []
    leave!([%{p | zone: zone}])
  end

  test "a skill scroll answers 0x704; the row is unchanged" do
    {c, p} = player!([{9, 0, @scroll, 1}])
    {[ack], zone} = use_item(p.zone, 0, 9)
    assert ack == <<0x16, 0x30, 0x04, 0x07, @scroll::little-16, 9>>
    assert Factory.item_instances({:character, c.id}) == [{9, 0, @scroll, 1}]
    leave!([%{p | zone: zone}])
  end

  test "a worn item: 0x722 with the item and box 8" do
    {_c, p} = player!([{8, 12, @sword, 1}])
    {[ack], zone} = use_item(p.zone, 12, 8)
    assert ack == <<0x16, 0x30, 0x22, 0x07, @sword::little-16, 8>>
    leave!([%{p | zone: zone}])
  end

  test "0x3019 is accepted without an answer" do
    {_c, p} = player!([])
    {[], zone} = p.zone |> send!(<<0x19, 0x30>>) |> bodies!()
    leave!([%{p | zone: zone}])
  end
end
