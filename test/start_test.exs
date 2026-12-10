defmodule Pinata.StartTest do
  # Stops and restarts the application and sets environment variables, so it cannot run async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @moduletag :tmp_dir
  @moduletag capture_log: true

  @supervisors [Persistence.Supervisor, Cluster.Root, Login.Supervisor, WorldManager.Supervisor, Zone.Supervisor]

  setup do
    # a Zone connection of the previous test saves while it ends
    :ok = TestSessions.wait_none()
    :ok = Application.stop(:pinata)
    config = System.fetch_env!("PINATA_CONFIG")

    on_exit(fn ->
      System.put_env("PINATA_CONFIG", config)
      System.delete_env("PINATA_PARTS")
      _ = Application.stop(:pinata)
      :ok = Application.start(:pinata)
    end)
  end

  defp connect(port) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    assert {:ok, <<4, 0x07, 0x08, seed::little-16>>} = :gen_tcp.recv(socket, 5, 1000)
    {socket, Proto.Cipher.new(seed)}
  end

  defp encrypted(cipher, body) do
    {enc, cipher} = Proto.Cipher.crypt(cipher, body)
    {:ok, frame} = Proto.Framing.frame(enc)
    {frame, cipher}
  end

  # The ports of the stopped application of the test VM (TestPorts), so no listener uses a fixed port.
  defp ports(login \\ TestPorts.app().login) do
    %{wm: wm, zone: zone} = TestPorts.app()
    "[login]\nport = #{login}\n\n[world_manager]\nport = #{wm}\n\n[zone]\nport = #{zone}\n"
  end

  defp running, do: Enum.filter(@supervisors, &Process.whereis/1)

  defp use_file(tmp_dir, toml) do
    path = Path.join(tmp_dir, "pinata.toml")
    File.write!(path, "data_dir = #{inspect(System.fetch_env!("PINATA_TEST_DATA_DIR"))}\n" <> toml)
    System.put_env("PINATA_CONFIG", path)
  end

  # The job environment chooses the database (CI runs the suite against Postgres too), so the expected name follows it.
  defp database,
    do: if(String.starts_with?(System.fetch_env!("DATABASE_URL"), "sqlite:"), do: "sqlite", else: "postgres")

  test "with only data_dir and the ports set every supervisor starts", %{tmp_dir: tmp_dir} do
    %{login: login, wm: wm, zone: zone} = TestPorts.app()
    use_file(tmp_dir, ports())
    log = TestLog.capture(fn -> assert :ok = Application.start(:pinata) end)
    assert running() == @supervisors
    assert Process.whereis(Cluster.DataDigest) == nil
    assert Process.whereis(Cluster.NodeLog) == nil
    assert Process.whereis(Login.WorldWatch) == nil

    assert log =~ "[info] Login: listening on 0.0.0.0:#{login}\n"
    assert log =~ "[info] WorldManager: listening on 0.0.0.0:#{wm}\n"
    assert log =~ "[info] Zone: listening on 0.0.0.0:#{zone}\n"
    assert log =~ "[info] Zone: 12 of 537 NPC rows skipped: their map does not run\n"

    for line <- [
          "[warning] Zone: merchant UrgSwaItemMct sells nothing: no shop list in tables/NPCItemList\n",
          "[warning] Zone: shop list of BeraSkillHal: no item named ManaBurn13, left out\n"
        ] do
      assert length(String.split(log, line)) == 2
    end

    assert log =~ "[info] WorldManager: Zone node #{node()} joined world 0 at 127.0.0.1:#{zone}, 88 maps\n"
    assert log =~ "[info] Zone: world 0: 88 map instances started\n"
    assert Registry.count(Zone.MapRegistry) == 88

    assert log =~
             "[info] Pinata: node started, parts login, world_manager, zone, single-node mode, database #{database()}\n"

    refute log =~ System.fetch_env!("DATABASE_URL")
    refute log =~ "test.db"
    refute log =~ "pinata.db"

    for port <- [login, wm, zone] do
      {socket, cipher} = connect(port)

      # 0x0807 reaches the Zone stub handler, which ignores it; the socket stays open. Login and WorldManager close on it: they expect 0x0C65 and 0x0C0F.
      {seed_packet, cipher} = if port in [login, wm], do: {<<>>, cipher}, else: encrypted(cipher, <<0x07, 0x08, 0, 0>>)
      :ok = :gen_tcp.send(socket, seed_packet)
      {heartbeat, _cipher} = encrypted(cipher, <<0x04, 0x08>>)
      :ok = :gen_tcp.send(socket, heartbeat)
      assert {:ok, <<2, 5, 8>>} = :gen_tcp.recv(socket, 3, 1000)
    end

    # a normal stop is not a lost Zone node
    stop_log = TestLog.capture(fn -> assert :ok = Application.stop(:pinata) end)
    refute stop_log =~ "lost"
  end

  test "with a valid file every supervisor starts", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, "public_host = \"203.0.113.7\"\n\n" <> ports())
    assert :ok = Application.start(:pinata)
    assert running() == @supervisors
  end

  test "with game_log.enabled = false an operation writes no game log row", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, "[game_log]\nenabled = false\n\n" <> ports())
    assert :ok = Application.start(:pinata)
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    {:ok, id} = Persistence.create_account("nolog", "pw")
    c = Factory.character(id)
    assert {:ok, _} = Persistence.load_character(0, id, c.id)
    assert repo.query!("SELECT count(*) FROM game_log").rows == [[0]]
  end

  test "a file with two errors reports both and the node does not start", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, "bogus = 1\n\n[login]\nport = 0\n")

    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)

    assert output =~ "bogus: unknown key"
    assert output =~ "login.port: "
    assert running() == []
  end

  test "a missing or damaged block data file of a field map stops the start", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, ports())
    path = GameData.DataFile.path(System.fetch_env!("PINATA_TEST_DATA_DIR"), "BlockInfo/Rou.shbd")
    off = path <> ".off"

    on_exit(fn ->
      File.rm(path)
      File.rename!(off, path)
    end)

    File.rename!(path, off)
    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)
    assert output =~ "Invalid game data, the node does not start:"
    assert output =~ "map Rou: BlockInfo/Rou.shbd: file not found"
    assert running() == []

    File.write!(path, <<1, 2, 3>>)
    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)
    assert output =~ "map Rou: BlockInfo/Rou.shbd: damaged block data"
    assert running() == []
  end

  # Moves a file of the data directory away; the on_exit puts it back (unless the test did) before the restart.
  defp move_away(rel) do
    path = GameData.DataFile.path(System.fetch_env!("PINATA_TEST_DATA_DIR"), rel)
    off = path <> ".off"

    on_exit(fn ->
      if File.exists?(off) do
        File.rm(path)
        File.rename!(off, path)
      end
    end)

    File.rename!(path, off)
    {path, off}
  end

  defp start_error do
    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)
    assert output =~ "Invalid game data, the node does not start:"
    assert running() == []
    output
  end

  test "a missing item table stops the start and names the file", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, ports())

    tables = [
      "shn/ItemInfo.shn",
      "shn/ItemInfoServer.shn",
      "shn/ItemServerEquipTypeInfo.shn",
      "shn/BelongTypeInfo.shn",
      "shn/UseClassTypeInfo.shn"
    ]

    for rel <- tables ++ ["shn/ItemMoney.shn", "shn/ItemSort.shn", "shn/KQItem.shn"] do
      {path, off} = move_away(rel)
      assert start_error() =~ "#{rel}: file not found"
      File.rename!(off, path)
    end
  end

  test "a damaged item table stops the start", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, ports())
    {path, _off} = move_away("shn/ItemInfoServer.shn")
    File.write!(path, <<1, 2, 3>>)
    assert start_error() =~ "shn/ItemInfoServer.shn: truncated SHN file"
  end

  test "an enum value outside its set stops the start and names file and row", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, ports())
    {path, off} = move_away("shn/ItemInfo.shn")

    # Class of data row 1 set to 99; the file is written unencrypted (header flag 0).
    {:ok, plain} = GameData.Shn.decrypt(File.read!(off))
    <<_::binary-size(0x30), cols::little-32, _::binary>> = plain
    at = 0x34 + cols * 56 + 104
    <<a::binary-size(^at), _class::little-32, b::binary>> = plain
    <<head::binary-size(0x1C), _flag::32, tail::binary>> = a <> <<99::little-32>> <> b
    File.write!(path, head <> <<0::32>> <> tail)

    assert start_error() =~ ~s|shn/ItemInfo.shn row 1: column "Class": 99 is not a value of the enum|
  end

  test "a missing table of the Client data check stops the start and names the file", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, ports())
    path = GameData.DataFile.path(System.fetch_env!("PINATA_TEST_DATA_DIR"), "shn/View/MapViewInfo.shn")
    off = path <> ".off"
    on_exit(fn -> File.rename!(off, path) end)

    File.rename!(path, off)
    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)
    assert output =~ "Invalid game data, the node does not start:"
    assert output =~ "shn/View/MapViewInfo.shn: file not found (needed for the Client data check)"
    assert running() == []
  end

  test "a missing data directory stops the start and names the import task", %{tmp_dir: tmp_dir} do
    missing = Path.join(tmp_dir, "nope")
    path = Path.join(tmp_dir, "pinata.toml")
    File.write!(path, "data_dir = #{inspect(missing)}\n")
    System.put_env("PINATA_CONFIG", path)

    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)

    assert output =~ "GameData.Release.import_data"
    assert output =~ "mix pinata.import_data"
    assert output =~ missing
    assert running() == []
  end

  test "a port in use is one line on standard error and the node does not start", %{tmp_dir: tmp_dir} do
    {:ok, listener} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listener)
    use_file(tmp_dir, ports(port))

    output = capture_io(:stderr, fn -> assert {:error, _reason} = Application.start(:pinata) end)
    :ok = :gen_tcp.close(listener)

    assert output =~ "Login: cannot listen on port #{port}: address already in use. The node does not start."
    assert running() == []
  end

  test "PINATA_PARTS=login starts only the Login part", %{tmp_dir: tmp_dir} do
    use_file(tmp_dir, ports())
    System.put_env("PINATA_PARTS", "login")
    log = TestLog.capture(fn -> assert :ok = Application.start(:pinata) end)
    assert running() == [Persistence.Supervisor, Cluster.Root, Login.Supervisor]
    assert is_pid(Process.whereis(Cluster.DataDigest))
    assert is_pid(Process.whereis(Cluster.NodeLog))
    assert is_pid(Process.whereis(Login.WorldWatch))
    assert log =~ "[info] Pinata: node started, parts login, multi-node mode, database #{database()}\n"
    connect(TestPorts.app().login)
    assert {:error, :econnrefused} = :gen_tcp.connect(~c"127.0.0.1", TestPorts.app().wm, [:binary, active: false])
  end
end
