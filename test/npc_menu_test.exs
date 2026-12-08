defmodule NpcMenuTest do
  # End-to-end over real sockets: the NPC menu and the open NPC (docs/technical/flows/npc-menu.md). Players from the
  # test driver; the window bytes are the captured payloads of 26_11_15_buy-equip-storage-sell (file lines 330 and
  # 134, capture-validation §8.1).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  # RouN: Blacksmith James (5645, 8824, mob id 28), Zach (5709, 8541, mob id 88); the point is within 1000 units of
  # both. The town portal NPC Gate_Town (5874, 6530) is farther than 1000 from James.
  @smiths %{login_x: 5680, login_y: 8680}
  @town %{login_x: 5874, login_y: 6600}

  @transcript Path.expand("replay/transcripts/26_11_15_buy-equip-storage-sell.txt", __DIR__)

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.wait_none()
    Persistence.Repo.active().query!("DELETE FROM accounts")
    :ok
  end

  # -- helpers

  # the payload of a server packet of the transcript, by file line (1-based)
  defp captured(line, opcode) do
    [_time, _conn, "S", ^opcode, hex | _rest] =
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

  # -- tests

  test "Zach's menu and window, a second click ignored, 0x200B, then James's menu and window" do
    p = in_world(endpoints(), "npcmenu", "Npc1", create: @smiths)
    zach = npc_handle("RouWeaponTitleMctZach")
    james = npc_handle("RouSmithJames")
    # the captured handles of the two NPCs (the replay masks them as object handles)
    assert {zach, james} == {17_087, 17_084}

    {[<<0x1C, 0x20, 0x58, 0x00>>], zone} = p.zone |> click(zach) |> bodies!()
    {[window], zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
    assert window == <<0x0B, 0x3C>> <> captured(330, "0x3C0B")

    # the shop of Zach is open: a click on James and on Zach is ignored (P02-B31 fixed)
    {[], zone} = zone |> click(james) |> bodies!()
    {[], zone} = zone |> click(zach) |> bodies!()

    # 0x200B closes it; James answers his menu, then the weapon window
    {[], zone} = zone |> send!(<<0x0B, 0x20>>) |> bodies!()
    {[<<0x1C, 0x20, 0x1C, 0x00>>], zone} = zone |> click(james) |> bodies!()
    {[window], zone} = zone |> send!(<<0x1D, 0x20, 1>>) |> bodies!()
    assert window == <<0x09, 0x3C>> <> captured(134, "0x3C09")

    leave!([%{p | zone: zone}])
  end

  test "a click on James from out of range answers nothing" do
    p = in_world(endpoints(), "npcmenu", "Npc1", create: @town)
    {[], zone} = p.zone |> click(npc_handle("RouSmithJames")) |> bodies!()
    leave!([%{p | zone: zone}])
  end
end
