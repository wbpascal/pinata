defmodule MapEntryTest do
  # End-to-end over real sockets: the map-entry bursts of a fresh character, the login-time requests and the
  # dropping of known but unbuilt packets. Expected bytes are written out from docs/technical/flows/map-entry.md.
  use ExUnit.Case, async: false
  import TestDriver, only: [connect: 1, world_login: 1, char_login: 2, map_login: 1, wait_until: 1]
  import Ecto.Query

  @moduletag capture_log: true

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    {:ok, id} = Persistence.create_account("admin", "pw")

    character =
      Factory.character(id, %{
        slot: 0,
        name: "Test1235",
        level: 1,
        race: 1,
        class: 1,
        gender: 0,
        hair: 1,
        hair_color: 2,
        face: 3,
        login_map: "RouN",
        login_x: 6477,
        login_y: 9844,
        hp: 52,
        sp: 10
      })

    Factory.item(character.id, 10, 1250)
    %{cid: character.id, uid: id}
  end

  # -- helpers

  defp send!(client, body) when is_binary(body) do
    {:ok, client} = TestClient.send_raw(client, body)
    client
  end

  defp send!(client, packet) do
    {:ok, client} = TestClient.send_packet(client, packet)
    client
  end

  defp next!(client) do
    assert {:ok, body, client} = TestClient.recv_raw(client)
    {body, client}
  end

  defp recv!(client, body) do
    assert {:ok, ^body, client} = TestClient.recv_raw(client)
    client
  end

  # "Nothing": a heartbeat whose 0x0805 is the next packet.
  defp nothing!(client), do: client |> send!(<<0x04, 0x08>>) |> recv!(<<0x05, 0x08>>)

  defp ack_1003, do: <<0x03, 0x10, "127.0.0.1", 0::56, TestPorts.app().zone::little-16>>

  # world login, 0x1001 and the Zone connection that has sent 0x1801
  defp entering do
    {wm, handle} = world_login("admin")
    {body, wm} = char_login(wm, 0)
    assert body == ack_1003()
    wm = TestClient.option_pushes!(wm)
    zone = TestPorts.endpoint(:zone) |> connect() |> send!(map_login(handle))
    {wm, zone, handle}
  end

  # the first burst, read and checked; returns the handle of 0x1802
  defp first_burst(zone, cid) do
    expected_before = [
      <<0x38, 0x10, cid::little-32, "Test1235", 0::96, 0, 1, 0::64, 0::16, 0::16, 0::16, 0::16, 52::little-32,
        10::little-32, 0::32, 0::32, 0::64, "RouN", 0::64, 6477::little-32, 9844::little-32, 90, 0::48, 0, 0::32, 0::16,
        0, 0::32>>,
      # gender 0, class 1, race 1: 0b0_00001_01
      <<0x39, 0x10, 0x05, 1, 2, 3>>,
      <<0x3A, 0x10, cid::little-32, 1, 0>>,
      <<0x3B, 0x10, cid::little-32, 0::16, 12, 0, 0::16, 0::16>>,
      <<0xCE, 0x10, cid::little-32, 0::16>>,
      <<0xD7, 0x10, cid::little-32, 0::16>>,
      <<0x3D, 0x10, 0, 3, 0::16, cid::little-32, 0::16>>,
      <<0x3E, 0x10, 0::16>>,
      # box 8 with the worn weapon 1250 in slot 10: the payload of index 33 of 26_11_15_walk-run-portals with the
      # flag byte 0x01; no box 9 (empty) and no box 12; box 15 empty
      <<0x47, 0x10>> <>
        Base.decode16!(
          "010801450a20e20400000000000000ffff00000000ffff00000000ffff00000000ffff000000000000000000000000" <>
            "000000000000000000ffffffffffffffffff0000000000000000",
          case: :lower
        ),
      <<0x47, 0x10, 0, 15, 1>>,
      <<0x49, 0x10, 0, 0, 0::16, 0::16>>,
      <<0x4A, 0x10, 0::16>>,
      <<0x48, 0x10, 0xFF, 0xFF, 0xFF, 0xFF>>,
      <<0xDE, 0x10, 0::64, 1_000_000::little-64>>,
      <<0x1E, 0x44, 0::128>>
    ]

    zone =
      Enum.reduce(expected_before, zone, fn expected, zone ->
        {body, zone} = next!(zone)
        assert body == expected
        zone
      end)

    {body, zone} = next!(zone)
    assert <<0x02, 0x18, handle::little-16, _::binary>> = body
    assert handle in 8000..9499

    assert body ==
             <<0x02, 0x18, handle::little-16, 0::64, 0::64, 0::size(128 * 8), 52::little-32, 10::little-32, 0::32,
               0::32, 15::little-32, 7::little-32, 0::size(64 * 8), 6477::little-32, 9844::little-32>>

    {handle, zone}
  end

  defp refresh_flags,
    do:
      [0x10, 0x11, 0x24, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B] ++
        [0x00, 0x01, 0x02, 0x03, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]

  defp second_burst(handle) do
    unequip = for slot <- 1..29, do: <<0x04, 0x1C, handle::little-16, slot>>

    params =
      for flag <- refresh_flags(), into: <<>> do
        value = %{0x10 => 52, 0x11 => 10}[flag] || 0
        <<flag, value::little-32>>
      end

    [
      <<0xE4, 0x10, 0::32, 0::16>>,
      <<0xE7, 0x10, 0::32, 0::16>>,
      <<0xEA, 0x10, 0::32, 0::16>>
    ] ++
      unequip ++
      [
        # item 1250 (class 5, weapon) in slot 10, upgrade 0, no licence mob
        <<0x05, 0x1C, handle::little-16, 1250::little-16, 0, 10, 0xFF, 0xFF, 0xFF>>,
        <<0x3A, 0x58, 2>>,
        :npcs,
        <<0x5B, 0x10, 0>>,
        <<0x3E, 0x20, 33::little-16, 127::little-16>>,
        <<0x10, 0x90, 5>>,
        <<0x2B, 0x18, 1>>,
        <<0x23, 0x11, 0, 0>> <> :binary.copy(<<0xFF>>, 48),
        <<0x2C, 0x48, 0::16>>,
        <<0xD4, 0x10, 0>>,
        <<0x27, 0x18, 0::32>>,
        <<0x35, 0x10, 26>> <> params,
        <<0x0E, 0x24, 52::little-32, 1::little-16>>,
        <<0x0F, 0x24, 10::little-32>>,
        <<0x5F, 0x24, 0::32>>
      ]
  end

  defp expect_all(client, expected) do
    Enum.reduce(expected, client, fn
      :npcs, client ->
        npc_lists!(client)

      e, client ->
        {body, client} = next!(client)
        assert body == e
        client
    end)
  end

  # The 29 standing NPCs of RouN, all shown (no distance limit), in two 0x1C09 of 28 and 1 in walk order from the
  # entrant at 6477, 9844.
  defp npc_lists!(client) do
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    npcs = :sys.get_state(map).npc_index
    order = npcs |> Enum.map(fn {h, n} -> {h, {n.x, n.y}} end) |> Zone.Grid.walk_order({6477, 9844}, 8000)
    assert length(order) == 29
    {first, client} = next!(client)
    {second, client} = next!(client)

    assert [first, second] ==
             for(
               chunk <- Enum.chunk_every(order, 28),
               do: Proto.encode(%Proto.Packets.BriefinfoMobCmd{mobs: for(h <- chunk, do: npcs[h].brief)})
             )

    client
  end

  # the entry with both Zone bursts checked byte for byte; returns the WorldManager session handle
  defp checked_entry(cid) do
    {wm, zone, wm_handle} = entering()
    {handle, zone} = first_burst(zone, cid)
    zone = zone |> send!(<<0x03, 0x18>>) |> expect_all(second_burst(handle))
    {wm, zone, wm_handle}
  end

  defp wm_burst(wm) do
    wm =
      expect_all(wm, [
        <<0x97, 0x10, 0::32, 0>>,
        <<0x12, 0x10, 0::32>>,
        <<0x14, 0x94, 0::160, 0::32, 0, 0, 3, 0::16>>,
        <<0x26, 0x58, 0::16>>,
        <<0xD9, 0x10, 0>>
      ])

    {body, wm} = next!(wm)
    assert <<0x49, 0x08, tm::binary-36, _zone::signed-8>> = body
    assert_now(tm)
    recv!(wm, <<0x2A, 0x18, 0>>)
  end

  defp assert_now(
         <<sec::little-32, min::little-32, hour::little-32, mday::little-32, mon::little-32, year::little-32,
           _wday::little-32, _yday::little-32, 0::32>>
       ) do
    now = Clock.system_time(:second)
    {date, _time} = local = Clock.local_time(now)
    sent = {{year + 1900, mon + 1, mday}, {hour, min, sec}}
    assert elem(sent, 0) == date
    assert abs(seconds(sent) - seconds(local)) <= 2
  end

  defp seconds(datetime), do: :calendar.datetime_to_gregorian_seconds(datetime)

  # -- tests

  test "a fresh character: both Zone bursts and the WorldManager burst, byte for byte", %{cid: cid} do
    {wm, zone, _handle} = checked_entry(cid)
    wm |> wm_burst() |> nothing!()
    nothing!(zone)
  end

  test "the login-time requests of the WorldManager", %{cid: cid} do
    {wm, zone, _wm_handle} = entering()
    {_handle, _zone} = first_burst(zone, cid)

    wm =
      wm
      |> send!(<<0x04, 0x70>>)
      |> recv!(<<0x05, 0x70, 0, 0::size(24 * 8)>>)
      |> send!(<<0x0C, 0x70>>)
      |> recv!(<<0x0D, 0x70, 0, 0::size(392 * 8)>>)
      |> send!(<<0x06, 0x7C>>)
      |> recv!(<<0x07, 0x7C, 0xB1, 0x0D, 0::16>>)
      |> send!(<<0x1B, 0x58>>)

    {body, wm} = next!(wm)
    assert <<0x1C, 0x58, unix::little-signed-32, tm::binary-36>> = body
    assert abs(unix - Clock.system_time(:second)) <= 2
    assert_now(tm)
    # a second 0x581B gets nothing
    wm |> send!(<<0x1B, 0x58>>) |> nothing!()
  end

  test "the login-time requests of the Zone", %{cid: cid} do
    {_wm, zone, _handle} = checked_entry(cid)

    zone
    |> send!(<<0x2C, 0x30, 0::16>>)
    |> recv!(<<0x2D, 0x30, 0, 0>>)
    |> send!(<<0x20, 0x30, 0::16>>)
    |> recv!(<<0x21, 0x30, 0x41, 0x10, 3, 0::16>>)
    |> send!(<<0x0B, 0x20>>)
    |> nothing!()
  end

  test "known but unbuilt packets are dropped with one debug line, unknown ones close", %{cid: cid} do
    {wm, zone, _handle} = checked_entry(cid)
    wm = wm_burst(wm)
    # 0x2003, the legacy move, stays unbuilt (Z02-B1)
    unbuilt = <<0x03, 0x20, 0::64>>

    log =
      TestLog.capture(fn ->
        Process.put(:zone, zone |> send!(unbuilt) |> nothing!())
        wm |> send!(<<0x11, 0x70, 0::size(24 * 8)>>) |> nothing!()
      end)

    assert [_] = Regex.scan(~r/\[debug\] Zone: dropped a known but unbuilt packet 0x2003, peer 127\.0\.0\.1:/, log)
    assert [_] = Regex.scan(~r/dropped a known but unbuilt packet 0x2003/, log)

    assert [_] =
             Regex.scan(~r/\[debug\] WorldManager: dropped a known but unbuilt packet 0x7011, peer 127\.0\.0\.1:/, log)

    assert [_] = Regex.scan(~r/dropped a known but unbuilt packet 0x7011/, log)

    log =
      TestLog.capture(fn ->
        zone = send!(Process.get(:zone), <<0xFE, 0xFF>>)
        assert TestClient.recv_raw(zone) == {:error, :closed}
      end)

    assert log =~ "[info] Zone: connection closed: unknown opcode 0xFFFE, peer 127.0.0.1:"
  end

  test "an entry failure after the ticket answers 0x1804 {0x142, 0xFF} and closes with a warning" do
    {wm, handle} = world_login("admin")
    {body, _wm} = char_login(wm, 0)
    assert body == ack_1003()
    Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)

    log =
      TestLog.capture(fn ->
        zone = TestPorts.endpoint(:zone) |> connect() |> send!(map_login(handle))
        zone = recv!(zone, <<0x04, 0x18, 0x42, 0x01, 0xFF>>)
        assert TestClient.recv_raw(zone) == {:error, :closed}
      end)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map entry failed: database failure, peer/, log)
    assert [_] = Regex.scan(~r/map entry failed/, log)
  end

  # the map instance (suspended) has the call of a connection in its mailbox
  defp waiting?(map, request) do
    {:messages, messages} = Process.info(map, :messages)
    Enum.any?(messages, &match?({:"$gen_call", _from, call} when elem(call, 0) == request, &1))
  end

  test "a map instance that dies under the entry closes without 0x1804, one line" do
    {wm, handle} = world_login("admin")
    {body, _wm} = char_login(wm, 0)
    assert body == ack_1003()
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    :ok = :sys.suspend(map)

    log =
      TestLog.capture(fn ->
        zone = TestPorts.endpoint(:zone) |> connect() |> send!(map_login(handle))
        wait_until(fn -> waiting?(map, :enter) end)
        Process.exit(map, :kill)
        assert TestClient.recv_raw(zone) == {:error, :closed}
      end)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance lost, peer/, log)
    refute log =~ "map entry failed"
    wait_until(fn -> match?({:ok, pid} when pid != map, Zone.MapInstance.whereis(0, "RouN")) end)
  end

  test "a map instance that does not answer the entry closes without 0x1804, one line; the late player is removed" do
    Application.put_env(:pinata, :map_call_ms, 300)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    {wm, handle} = world_login("admin")
    {body, _wm} = char_login(wm, 0)
    assert body == ack_1003()
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    # suspended, never killed: the map instance RouN is shared by every socket test
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)

    log =
      TestLog.capture(fn ->
        zone = TestPorts.endpoint(:zone) |> connect() |> send!(map_login(handle))
        wait_until(fn -> waiting?(map, :enter) end)
        assert TestClient.recv_raw(zone) == {:error, :closed}
      end)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer/, log)
    refute log =~ "map entry failed"
    refute log =~ "map instance lost"
    :ok = :sys.resume(map)
    wait_until(fn -> :sys.get_state(map).players == %{} end)
    assert Zone.MapInstance.whereis(0, "RouN") == {:ok, map}
  end

  defp saved_at!(cid, {x, y}),
    do: Persistence.Repo.active().query!("UPDATE characters SET login_x = #{x}, login_y = #{y} WHERE id = #{cid}")

  # the position of 0x1802, the packets before it skipped
  defp placed!(zone) do
    case next!(zone) do
      {<<0x02, 0x18, _::binary>> = body, zone} ->
        <<x::little-32, y::little-32>> = binary_part(body, byte_size(body) - 8, 8)
        {{x, y}, zone}

      {_other, zone} ->
        placed!(zone)
    end
  end

  defp row(cid), do: Persistence.Repo.active().get!(Persistence.Character, cid)

  test "a character saved on a blocked cell enters on a free cell next to it, and that point is saved", %{cid: cid} do
    saved_at!(cid, {4801, 4700})
    {wm, zone, _handle} = entering()
    {point, zone} = placed!(zone)
    assert point in [{4813, 4679}, {4789, 4679}]
    TestClient.close(zone)
    TestClient.close(wm)
    wait_until(fn -> {row(cid).login_x, row(cid).login_y} == point end)
  end

  test "a character saved far outside the walkable area enters at the regen point", %{cid: cid} do
    saved_at!(cid, {100, 200})
    {_wm, zone, _handle} = entering()
    assert {{6445, 8630}, _zone} = placed!(zone)
  end

  test "no free cell around the saved point nor the regen point answers 0x1804 {0x142, 0xFF} and closes" do
    {:ok, real} = GameData.BlockData.load(System.fetch_env!("PINATA_TEST_DATA_DIR"), "RouN")
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    blocked = %{real | bits: :binary.copy(<<0xFF>>, byte_size(real.bits))}
    :sys.replace_state(map, &%{&1 | block_data: blocked})
    on_exit(fn -> :sys.replace_state(map, &%{&1 | block_data: real}) end)
    {wm, handle} = world_login("admin")
    {body, _wm} = char_login(wm, 0)
    assert body == ack_1003()

    log =
      TestLog.capture(fn ->
        zone = TestPorts.endpoint(:zone) |> connect() |> send!(map_login(handle))
        zone = recv!(zone, <<0x04, 0x18, 0x42, 0x01, 0xFF>>)
        assert TestClient.recv_raw(zone) == {:error, :closed}
      end)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map entry failed: no free cell, peer/, log)
    assert [_] = Regex.scan(~r/map entry failed/, log)
  end

  test "a map entry that fails after the load ends the stay with the game log row world_lost", %{cid: cid, uid: uid} do
    {:ok, real} = GameData.BlockData.load(System.fetch_env!("PINATA_TEST_DATA_DIR"), "RouN")
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    blocked = %{real | bits: :binary.copy(<<0xFF>>, byte_size(real.bits))}
    :sys.replace_state(map, &%{&1 | block_data: blocked})
    on_exit(fn -> :sys.replace_state(map, &%{&1 | block_data: real}) end)
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {wm, handle} = world_login("admin")
    {body, _wm} = char_login(wm, 0)
    assert body == ack_1003()

    zone = TestPorts.endpoint(:zone) |> connect() |> send!(map_login(handle))
    zone = recv!(zone, <<0x04, 0x18, 0x42, 0x01, 0xFF>>)
    assert TestClient.recv_raw(zone) == {:error, :closed}

    wait_until(fn ->
      stay(cid) == [
        {"world_entered", uid, cid, "RouN", nil},
        {"world_lost", uid, cid, "RouN", %{"reason" => "entry_failed"}}
      ]
    end)
  end

  # The game log rows of a character, in order.
  defp stay(cid) do
    Persistence.Repo.active().all(
      from(g in Persistence.GameLog,
        where: g.character_id == ^cid,
        order_by: g.id,
        select: {g.type, g.account_id, g.character_id, g.map, g.details}
      )
    )
  end

  test "a closed Zone connection leaves the map; a new entry on the map succeeds", %{cid: cid} do
    {wm, zone, wm_handle} = checked_entry(cid)
    TestClient.close(zone)
    {:ok, map} = Zone.MapInstance.whereis(0, "RouN")
    wait_until(fn -> map_size(:sys.get_state(map).players) == 0 end)

    Process.put(:wm, wm)

    wait_until(fn ->
      {body, wm} = char_login(Process.get(:wm), 0)
      Process.put(:wm, wm)
      body == ack_1003()
    end)

    {_handle, _zone} =
      TestPorts.endpoint(:zone)
      |> connect()
      |> send!(map_login(wm_handle))
      |> first_burst(cid)

    assert map_size(:sys.get_state(map).players) == 1
  end

  test "0x1038 carries the soul stone counters, 0x1802 the stone maxima of the level row" do
    player =
      TestDriver.in_world(TestDriver.endpoints(), "stones", "Stones", create: %{hp_stones: 3, sp_stones: 4})

    assert [base] = for(<<0x38, 0x10, _::binary>> = body <- player.first, do: body)
    assert {:ok, %Proto.Packets.CharClientBaseCmd{hp_stones: 3, sp_stones: 4}} = Proto.decode(base)

    assert [ack] = for(<<0x02, 0x18, _::binary>> = body <- player.first, do: body)

    assert {:ok, %Proto.Packets.MapLoginAck{param: %{max_hp_stone: 15, max_sp_stone: 7}}} = Proto.decode(ack)

    TestDriver.leave!([player])
  end

  describe "the item boxes of the map login" do
    @transcripts Path.expand("replay/transcripts", __DIR__)

    defp item_bodies(bodies), do: for(<<0x47, 0x10, _::binary>> = body <- bodies, do: body)

    # the captured 0x1047 of boxes 9 and 8 of the connection, with flag bits 1 to 7 cleared (unwritten in the original)
    defp captured_boxes(transcript, conn) do
      for %{dir: :server, opcode: 0x1047, conn: ^conn, payload: <<count, box, flag, items::binary>>} <-
            transcript.packets,
          box in [8, 9],
          do: <<0x47, 0x10, count, box, Bitwise.band(flag, 1), items::binary>>
    end

    for {name, conn, n} <- [
          {"26_11_15_21c_expired-item", "zone#1", 1},
          {"26_12_04_53_items-bound-storage-arrange-equip-briefs", "zone#1", 2}
        ] do
      test "the 0x1047 of a captured burst: #{name}" do
        transcript = Replay.Transcript.read!(Path.join(@transcripts, unquote(name) <> ".txt"))
        character = TestDriver.account("items#{unquote(n)}", "Items#{unquote(n)}")

        transcript
        |> Replay.Items.from_burst(unquote(conn), {:character, character.id})
        |> Enum.each(&Factory.item_instance/1)

        player = TestDriver.in_world(TestDriver.endpoints(), "items#{unquote(n)}", "Items#{unquote(n)}")
        bodies = item_bodies(player.first)
        expected = captured_boxes(transcript, unquote(conn))

        assert expected != []
        assert Enum.drop(bodies, -1) == expected
        refute Enum.any?(bodies, &match?(<<0x47, 0x10, _count, 12, _::binary>>, &1))
        assert List.last(bodies) == <<0x47, 0x10, 0, 15, 1>>
        TestDriver.leave!([player])
      end
    end

    test "an instance of an unknown item is not sent, its row stays, one warning line" do
      unknown = 65_535
      assert GameData.item(unknown) == :error
      character = TestDriver.account("unknown", "Unknown")
      Factory.item(character.id, 10, 1250)
      Factory.item(character.id, 12, unknown)

      log =
        TestLog.capture(fn ->
          Process.put(:player, TestDriver.in_world(TestDriver.endpoints(), "unknown", "Unknown"))
        end)

      line =
        ~r/\[warning\] Zone: map login: character #{character.id}: 1 item instances of unknown items not sent, peer /

      assert [_] = Regex.scan(line, log)

      player = Process.get(:player)
      # one record in box 8: the known weapon in slot 10, not the unknown item in slot 12
      assert [<<0x47, 0x10, 1, 8, 1, records::binary>>, <<0x47, 0x10, 0, 15, 1>>] = item_bodies(player.first)
      assert <<size, 10, 0x20, 1250::little-16, _::binary>> = records
      assert byte_size(records) == 1 + size

      TestDriver.leave!([player])
      assert {8, 12, unknown, 1} in Factory.item_instances({:character, character.id})
    end
  end
end
