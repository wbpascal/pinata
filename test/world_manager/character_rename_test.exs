defmodule WorldManager.CharacterRenameTest do
  use ExUnit.Case, async: false
  import TestDriver, only: [connect: 1]

  @moduletag capture_log: true

  import ExUnit.CaptureLog

  alias Proto.Packets.UserAvatarListReq
  alias Proto.Packets.UserClientVersionCheckReq
  alias Proto.Packets.UserLoginworldAck
  alias Proto.Packets.UserLoginworldReq
  alias Proto.Packets.UserUsLoginReq
  alias Proto.Packets.UserWorldselectAck
  alias Proto.Packets.UserWorldselectReq
  alias Proto.Packets.UserXtrapReq

  @key "20151116141627"

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, id} = Persistence.create_account("admin", "pw")
    %{id: id}
  end

  defp send!(client, packet) do
    {:ok, client} = TestClient.send_packet(client, packet)
    client
  end

  defp recv!(client, body) do
    assert {:ok, ^body, client} = TestClient.recv_raw(client)
    client
  end

  defp select(name) do
    client = connect(TestPorts.endpoint(:login))
    client = client |> send!(%UserClientVersionCheckReq{version_key: @key}) |> recv!(<<0x67, 0x0C, 1, 0>>)

    client =
      client
      |> send!(%UserUsLoginReq{user_name: name, password: "pw", spawnapps: <<0::160>>})
      |> send!(%UserXtrapReq{key_length: 0, key: ""})
      |> recv!(<<0x05, 0x0C, 1>>)

    assert {:ok, <<0x0A, 0x0C, _::binary>>, client} = TestClient.recv_raw(client)
    client = send!(client, %UserWorldselectReq{world_no: 0})
    assert {:ok, %UserWorldselectAck{world_status: 6, validate: key}, client} = TestClient.recv(client)
    {key, client}
  end

  # the client after the character list (0x0C14) has been read
  defp world_login(name \\ "admin") do
    {key, _login} = select(name)
    client = TestPorts.endpoint(:wm) |> connect() |> send!(%UserLoginworldReq{user_name: name, validate: key})
    assert {:ok, <<0x14, 0x0C, _::binary>>, client} = TestClient.recv_raw(client)
    client
  end

  defp capture(name, index) do
    transcript = "../replay/transcripts/#{name}.txt" |> Path.expand(__DIR__) |> Replay.Transcript.read!()
    Enum.find(transcript.packets, &(&1.index == index)).payload
  end

  @capture "26_11_16_37b_char-select-rename-refusals"

  defp rename(client, payload) do
    {:ok, client} = TestClient.send_raw(client, <<0x0F, 0x14, payload::binary>>)
    assert {:ok, body, client} = TestClient.recv_raw(client)
    {body, client}
  end

  defp request(slot, name), do: <<slot, String.pad_trailing(name, 20, <<0>>)::binary-20>>
  defp ack(slot, name, code), do: <<0x10, 0x14, request(slot, name)::binary, code::little-16>>

  defp three(id, test2 \\ %{}) do
    Factory.character(id, %{slot: 0, name: "Test1235"})
    Factory.character(id, Map.merge(%{slot: 1, name: "Test2"}, test2))
    Factory.character(id, %{slot: 2, name: "X37-Ren"})
  end

  # runs fun with the log captured at :debug; returns its result and the log
  defp logged(fun) do
    log = TestLog.capture(fn -> send(self(), {:logged, fun.()}) end)
    assert_received {:logged, result}
    {result, log}
  end

  defp refused(reason), do: ~r/\[debug\] WorldManager: rename with the rename right refused: #{reason}, peer /

  defp names(client) do
    {:ok, client} = TestClient.send_packet(client, %UserAvatarListReq{unset: 0})
    assert {:ok, %UserLoginworldAck{avatars: avatars}, client} = TestClient.recv(client)
    {Enum.map(avatars, &{&1.slot, &1.name}), client}
  end

  test "the bytes of capture 37b: rename, then the list", %{id: id} do
    three(id)
    assert capture(@capture, 176) == request(2, "X37Ren")
    {body, client} = world_login() |> rename(capture(@capture, 176))
    assert body == <<0x10, 0x14>> <> capture(@capture, 177)
    assert {[{0, "Test1235"}, {1, "Test2"}, {2, "X37Ren"}], _} = names(client)
  end

  test "a taken name answers 0xD1 (37b index 27 and scenario 52 at 361.966 s are the same bytes; P02-B42 fixed)", %{
    id: id
  } do
    three(id)
    # the plan's "index 29" is the transcript line; the packet index is two lower
    assert capture(@capture, 27) == request(2, "Test1235")
    # the capture's index 28 says 0xD0: the original renamed anyway
    {body, client} = world_login() |> rename(capture(@capture, 27))
    assert body == ack(2, "Test1235", 0xD1)
    assert {[{0, "Test1235"}, {1, "Test2"}, {2, "X37-Ren"}], _} = names(client)
  end

  test "a taken name in another letter case answers 0xD1", %{id: id} do
    three(id)
    {body, client} = world_login() |> rename(request(2, "TEST1235"))
    assert body == ack(2, "TEST1235", 0xD1)
    {body, _client} = rename(client, request(2, "test1235"))
    assert body == ack(2, "test1235", 0xD1)
  end

  test "an invalid name answers 0xD1", %{id: id} do
    three(id)
    long = String.duplicate("a", 17)
    {body, client} = world_login() |> rename(request(2, long))
    assert body == ack(2, long, 0xD1)
    {body, client} = rename(client, request(2, "X37 Sp"))
    assert body == ack(2, "X37 Sp", 0xD1)
    {body, client} = rename(client, <<2, 0::160>>)
    assert body == ack(2, "", 0xD1)
    {body, _client} = rename(client, request(2, String.duplicate("b", 16)))
    assert body == ack(2, String.duplicate("b", 16), 0xD0)
  end

  test "an empty or out-of-range slot answers 0xD1", %{id: id} do
    three(id)

    Enum.reduce([3, 6, 255], world_login(), fn slot, client ->
      {body, client} = rename(client, request(slot, "Free1"))
      assert body == ack(slot, "Free1", 0xD1)
      client
    end)
  end

  test "the own name in another letter case is accepted, and the old name is free", %{id: id} do
    three(id)
    {body, client} = world_login() |> rename(request(0, "TEST1235"))
    assert body == ack(0, "TEST1235", 0xD0)
    {body, client} = rename(client, request(2, "Free1"))
    assert body == ack(2, "Free1", 0xD0)
    {body, _client} = rename(client, request(1, "X37-Ren"))
    assert body == ack(1, "X37-Ren", 0xD0)
  end

  test "a database failure answers 0xD1", %{id: id} do
    three(id)
    client = world_login()
    Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)

    log =
      capture_log(fn ->
        {body, _client} = rename(client, request(2, "Free1"))
        assert body == ack(2, "Free1", 0xD1)
      end)

    assert log =~ "the database failed in rename_character"
  end

  # the capture answered 0x20D1 with slot 7 (index 227) and 0x20C0 (index 231)
  test "0xB409 without the rename right answers 0x20C3 with the slot of the request (P02-B34 fixed)", %{id: id} do
    three(id)
    payloads = [capture(@capture, 226), capture(@capture, 230), request(7, "Other"), request(4, "Other")]
    client = world_login()

    {client, log} =
      logged(fn ->
        Enum.reduce(payloads, client, fn payload, client ->
          {:ok, client} = TestClient.send_raw(client, <<0x09, 0xB4, payload::binary>>)
          assert {:ok, body, client} = TestClient.recv_raw(client)
          assert body == <<0x0C, 0xB4, 0xC3, 0x20>> <> payload
          client
        end)
      end)

    assert length(Regex.scan(refused("no rename right"), log)) == 2
    assert [_] = Regex.scan(refused("no character in slot 7"), log)
    assert [_] = Regex.scan(refused("no character in slot 4"), log)
    assert {[{0, "Test1235"}, {1, "Test2"}, {2, "X37-Ren"}], _} = names(client)
  end

  describe "0xB409 with the rename right" do
    defp change_ids(client) do
      {:ok, client} = TestClient.send_packet(client, %UserAvatarListReq{unset: 0})
      assert {:ok, %UserLoginworldAck{avatars: avatars}, client} = TestClient.recv(client)
      {Map.new(avatars, &{&1.slot, {&1.name, &1.need_change_id, &1.change_id_init, &1.change_id_row_no}}), client}
    end

    defp change_id(client, payload) do
      {:ok, client} = TestClient.send_raw(client, <<0x09, 0xB4, payload::binary>>)
      assert {:ok, body, client} = TestClient.recv_raw(client)
      {body, client}
    end

    test "capture 37b index 226: a taken name answers 0x20D1 with the slot of the request", %{id: id} do
      three(id, %{rename_right: true})
      client = world_login()
      {{body, client}, log} = logged(fn -> change_id(client, capture(@capture, 226)) end)
      assert [_] = Regex.scan(refused("name taken or unchanged"), log)
      # the capture's index 227 carries slot 7 (stack garbage, P02-B34 fixed)
      assert body == <<0x0C, 0xB4, 0xD1, 0x20>> <> capture(@capture, 226)
      assert {%{1 => {"Test2", 1, 0, 1}}, _} = change_ids(client)
    end

    test "capture 37b index 230: renamed, the bytes of index 231; the right is spent", %{id: id} do
      three(id, %{rename_right: true})
      client = world_login()
      {{body, client}, log} = logged(fn -> change_id(client, capture(@capture, 230)) end)
      assert body == <<0x0C, 0xB4>> <> capture(@capture, 231)

      renamed = ~r/\[info\] WorldManager: character renamed with the rename right: account \d+, slot 1, peer /
      assert [_] = Regex.scan(renamed, log)

      assert {%{1 => {"X37Id", 0, 0x64, 0}}, client} = change_ids(client)
      {{body, _client}, log} = logged(fn -> change_id(client, request(1, "X37Again")) end)
      assert body == <<0x0C, 0xB4, 0xC3, 0x20>> <> request(1, "X37Again")
      assert [_] = Regex.scan(refused("no rename right"), log)
    end

    test "the unchanged name answers 0x20D1, the own name in another case is accepted", %{id: id} do
      three(id, %{rename_right: true})
      {body, client} = world_login() |> change_id(request(1, "Test2"))
      assert body == <<0x0C, 0xB4, 0xD1, 0x20>> <> request(1, "Test2")
      {body, _client} = change_id(client, request(1, "TEST2"))
      assert body == <<0x0C, 0xB4, 0xC0, 0x20>> <> request(1, "TEST2")
    end

    test "an invalid name answers 0x20D3 and the right stays", %{id: id} do
      three(id, %{rename_right: true})
      long = String.duplicate("a", 17)
      client = world_login()
      {{body, client}, log} = logged(fn -> change_id(client, request(1, long)) end)
      assert body == <<0x0C, 0xB4, 0xD3, 0x20>> <> request(1, long)
      assert [_] = Regex.scan(refused("invalid name"), log)
      {body, client} = change_id(client, request(1, "X37 Sp"))
      assert body == <<0x0C, 0xB4, 0xD3, 0x20>> <> request(1, "X37 Sp")
      assert {%{1 => {"Test2", 1, 0, 1}}, _} = change_ids(client)
    end

    test "a database failure answers 0x20C5", %{id: id} do
      three(id, %{rename_right: true})
      client = world_login()
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)

      log =
        capture_log(fn ->
          {body, _client} = change_id(client, request(1, "Free1"))
          assert body == <<0x0C, 0xB4, 0xC5, 0x20>> <> request(1, "Free1")
        end)

      assert log =~ "the database failed in rename_character_by_right"
    end

    test "the list shows the right of the basic and of the premium item", %{id: id} do
      three(id, %{rename_right: true})
      assert {%{0 => {"Test1235", 0, 0x64, 0}, 1 => {"Test2", 1, 0, 1}}, _} = change_ids(world_login())

      {:ok, other} = Persistence.create_account("other", "pw")
      Factory.character(other, %{slot: 0, name: "Premium", rename_right: true, rename_resets_relations: true})
      assert {%{0 => {"Premium", 1, 1, 1}}, _} = change_ids(world_login("other"))
    end
  end
end
