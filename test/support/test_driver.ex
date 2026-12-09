defmodule TestDriver do
  @moduledoc """
  The test driver for a player in the world, on top of `TestClient` (see `docs/technical/testing.md`, "Test driver").

  It plays the path of the 2016 client over real sockets: login, world select, world login, character login `0x1001`
  with the option pushes, the map login `0x1801` on the Zone node that `0x1003` names, `0x1803` and the wait for the
  end of the entry. It also holds the helpers every end-to-end test needs: `connect/1`, `wait_until/2`,
  `map_login/2` and `leave!/2`. Test files do not define their own copies of these.

  Every account has the password "pw". The Login connection of a world login is left open, as the client leaves it.
  """

  import ExUnit.Assertions

  alias Proto.Packets.UserClientVersionCheckReq
  alias Proto.Packets.UserLoginworldAck
  alias Proto.Packets.UserLoginworldReq
  alias Proto.Packets.UserUsLoginReq
  alias Proto.Packets.UserWorldselectAck
  alias Proto.Packets.UserWorldselectReq
  alias Proto.Packets.UserXtrapReq

  @key "20151116141627"
  @password "pw"
  @idle Path.expand("../replay/transcripts/26_11_15_idle_in_world.txt", __DIR__)

  # the stored values of a new fighter at the start point of RouN ("Test1235" of the idle capture)
  @fresh %{
    slot: 0,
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
  }

  @type endpoint :: {charlist(), :inet.port_number()}
  @type endpoints :: %{required(:login) => endpoint(), required(:wm) => endpoint(), optional(atom()) => term()}

  @typedoc """
  A Zone connection after the map login: `handle` is the object handle of `0x1802`, `first` the bodies up to and
  including `0x1802`, `second` the bodies of the burst after `0x1803` (`[]` without `0x1803`). With `sync: :burst`
  the last body of `second` is `0x245F`; with `sync: :heartbeat` the `0x0805` is left out of both lists.
  """
  @type entry :: %{zone: TestClient.t(), handle: 0..0xFFFF, first: [binary()], second: [binary()]}

  @typedoc """
  A player of `in_world/4`: the entry, the WorldManager connection `wm`, the session handle `wm_handle`, the Zone
  port of `0x1003` and, with `create:`, the character id `id`.
  """
  @type t :: %{
          required(:wm) => TestClient.t(),
          required(:zone) => TestClient.t(),
          required(:wm_handle) => 0..0xFFFF,
          required(:handle) => 0..0xFFFF,
          required(:port) => :inet.port_number(),
          required(:first) => [binary()],
          required(:second) => [binary()],
          optional(:id) => pos_integer()
        }

  @doc "The Login and WorldManager endpoints of the application of the test VM (`TestPorts.app/0`)."
  @spec endpoints() :: endpoints()
  def endpoints, do: %{login: TestPorts.endpoint(:login), wm: TestPorts.endpoint(:wm)}

  @doc "Opens a connection to `{host, port}` (a bare port means `127.0.0.1`) and reads the seed packet `0x0807`."
  @spec connect(endpoint() | :inet.port_number()) :: TestClient.t()
  def connect(port) when is_integer(port), do: connect({~c"127.0.0.1", port})

  def connect({host, port}) do
    client = TestClient.connect(host, port)
    {:ok, <<0x07, 0x08, _::binary>>, client} = TestClient.recv_raw(client)
    client
  end

  @doc "Calls `fun` every 20 ms until it returns a truthy value; fails the test after `tries` sleeps."
  @spec wait_until((-> as_boolean(term())), non_neg_integer()) :: :ok
  def wait_until(fun, tries \\ 100) do
    cond do
      fun.() ->
        :ok

      tries == 0 ->
        flunk("condition not reached")

      true ->
        Process.sleep(20)
        wait_until(fun, tries - 1)
    end
  end

  @doc """
  The body of the captured `0x1801` (idle capture) with this session handle and character name. The 49 checksums are
  those of the 2016 client; every capture has the same.
  """
  @spec map_login(0..0xFFFF, String.t()) :: binary()
  def map_login(wm_handle, name \\ "Test1235") do
    transcript = Replay.Transcript.read!(@idle)

    %{payload: <<_handle::16, _name::binary-20, sums::binary-1568>>} =
      Enum.find(transcript.packets, &(&1.opcode == 0x1801 and &1.dir == :client))

    <<0x01, 0x18, wm_handle::little-16, Proto.Packet.pad(name, 20)::binary, sums::binary>>
  end

  @doc """
  Ends the players of `in_world/4` one after the other: closes the Zone and WorldManager connections of one player and
  waits until its session is gone (`TestSessions.count/1` with `call` went down by one), then the next. `call` runs
  `(part, module, function, args)` on the node of a part, as for `TestSessions.wait_none/1`; the default is the test
  VM, where the players of `endpoints/0` are, also under `PINATA_TEST_TOPOLOGY=multi`. Each leave
  thus reaches the others while their clients are still connected. Without it every socket closes at once when the
  test process exits, and a connection that gets the leave of another player after its own client closed writes
  `Zone: connection closed: send failed` (`warning`) after the test's log capture, or on a peer node where no capture
  reaches. A test whose players see each other (or see stub players that an `on_exit` takes out) calls it last, with
  every player that is still connected.
  """
  @spec leave!([t()], (atom(), module(), atom(), list() -> term())) :: :ok
  def leave!(players, call \\ fn _part, m, f, a -> apply(m, f, a) end) do
    Enum.each(players, fn %{zone: zone, wm: wm} ->
      before = TestSessions.count(call)
      _ = TestClient.close(zone)
      _ = TestClient.close(wm)
      wait_until(fn -> TestSessions.count(call) < before end)
    end)
  end

  @doc """
  Creates the account (password "pw") and its character in slot 0: a new level-1 fighter at the start point of RouN
  (6477, 9844). `attrs` override these values.
  """
  @spec account(String.t(), String.t(), map()) :: Persistence.Character.t()
  def account(account, character, attrs \\ %{}) do
    {:ok, id} = Persistence.create_account(account, @password)
    Factory.character(id, @fresh |> Map.put(:name, character) |> Map.merge(attrs))
  end

  @doc """
  A Login connection up to the read `0x0C05`: version check, login request, XTrap. The login answer (`0x0C0A` or a
  refusal) is the next packet.
  """
  @spec login(endpoints(), String.t()) :: TestClient.t()
  def login(endpoints \\ endpoints(), account) do
    endpoints.login
    |> connect()
    |> send!(%UserClientVersionCheckReq{version_key: @key})
    |> recv!(<<0x67, 0x0C, 1, 0>>)
    |> send!(%UserUsLoginReq{user_name: account, password: @password, spawnapps: <<0::160>>})
    |> send!(%UserXtrapReq{key_length: 0, key: ""})
    |> recv!(<<0x05, 0x0C, 1>>)
  end

  @doc "`login/2`, the world list `0x0C0A` and the selection of world 0; returns the key of `0x0C0C` and the client."
  @spec select(endpoints(), String.t()) :: {binary(), TestClient.t()}
  def select(endpoints \\ endpoints(), account) do
    assert {:ok, <<0x0A, 0x0C, _::binary>>, client} = TestClient.recv_raw(login(endpoints, account))
    client = send!(client, %UserWorldselectReq{world_no: 0})
    assert {:ok, %UserWorldselectAck{world_status: 6, validate: key}, client} = TestClient.recv(client)
    {key, client}
  end

  @doc """
  `select/2` and the world login: the WorldManager connection after the character list `0x0C14` was read, and the
  session handle. The Login connection stays open.
  """
  @spec world_login(endpoints(), String.t()) :: {TestClient.t(), 0..0xFFFF}
  def world_login(endpoints \\ endpoints(), account) do
    {key, _login} = select(endpoints, account)
    client = endpoints.wm |> connect() |> send!(%UserLoginworldReq{user_name: account, validate: key})
    assert {:ok, %UserLoginworldAck{worldmanager: handle}, client} = TestClient.recv(client)
    {client, handle}
  end

  @doc "Sends the character login `0x1001` for the slot; returns the next body and the client."
  @spec char_login(TestClient.t(), 0..255) :: {binary(), TestClient.t()}
  def char_login(wm, slot \\ 0) do
    wm = send!(wm, <<0x01, 0x10, slot>>)
    assert {:ok, body, wm} = TestClient.recv_raw(wm)
    {body, wm}
  end

  @doc """
  Opens a Zone connection and sends `0x1801`. Options:

  - `complete:` (default `true`): send `0x1803` after `0x1802`. With `false` the player stays in the loading step.
  - `sync:` (default `:heartbeat`): how the driver waits for the server. `:heartbeat` sends `0x0804` after its last
    packet and reads up to the `0x0805`. `:burst` sends no heartbeat and reads up to the last packet of the burst
    (`0x1802` without `0x1803`, `0x245F` with it).

  A `0x1804` fails the test.
  """
  @spec map_entry(endpoint(), 0..0xFFFF, String.t(), keyword()) :: entry()
  def map_entry(endpoint, wm_handle, character, opts \\ []) do
    opts = Keyword.validate!(opts, complete: true, sync: :heartbeat)
    zone = endpoint |> connect() |> send!(map_login(wm_handle, character))
    entered(zone, opts[:complete], opts[:sync])
  end

  defp entered(zone, false, :heartbeat) do
    {bodies, zone} = zone |> send!(<<0x04, 0x08>>) |> until!(0x0805)
    first = Enum.drop(bodies, -1)
    %{zone: zone, handle: handle!(first), first: first, second: []}
  end

  defp entered(zone, false, :burst) do
    {first, zone} = until!(zone, 0x1802)
    %{zone: zone, handle: handle!(first), first: first, second: []}
  end

  defp entered(zone, true, :heartbeat) do
    {first, zone} = until!(zone, 0x1802)
    {bodies, zone} = zone |> send!(<<0x03, 0x18>>) |> send!(<<0x04, 0x08>>) |> until!(0x0805)
    %{zone: zone, handle: handle!(first), first: first, second: Enum.drop(bodies, -1)}
  end

  defp entered(zone, true, :burst) do
    {first, zone} = until!(zone, 0x1802)
    {second, zone} = zone |> send!(<<0x03, 0x18>>) |> until!(0x245F)
    %{zone: zone, handle: handle!(first), first: first, second: second}
  end

  @doc "Sends `0x1803` and a heartbeat and reads up to the `0x0805`: the burst after a `0x1809` or a map login."
  @spec complete(TestClient.t()) :: TestClient.t()
  def complete(zone) do
    {_bodies, zone} = zone |> send!(<<0x03, 0x18>>) |> send!(<<0x04, 0x08>>) |> until!(0x0805)
    zone
  end

  @doc """
  Brings the character of the account into the world: `world_login/2`, `0x1001` (slot 0), the option pushes, then
  `map_entry/4` on port of `0x1003` on `127.0.0.1`. Options, besides those of `map_entry/4`:

  - `create:` a map of character attributes: `account/3` runs first and the result has the character id as `id`.
    Without it the account and the character must exist.
  - `slot:` (default `0`): the slot of the character list that `0x1001` selects.
  - `wm_burst:` (default `false`): read the WorldManager connection up to `0x182A`, the last packet of its burst
    after `0x1803`. Otherwise that burst is still unread on `wm`.
  """
  @spec in_world(endpoints(), String.t(), String.t(), keyword()) :: t()
  def in_world(endpoints, account, character, opts \\ []) do
    opts = Keyword.validate!(opts, create: nil, complete: true, sync: :heartbeat, wm_burst: false, slot: 0)
    created = if opts[:create], do: %{id: account(account, character, opts[:create]).id}, else: %{}
    {wm, wm_handle} = world_login(endpoints, account)
    {body, wm} = char_login(wm, opts[:slot])
    assert <<0x03, 0x10, _ip::binary-16, port::little-16>> = body
    wm = TestClient.option_pushes!(wm)
    entry = map_entry({~c"127.0.0.1", port}, wm_handle, character, Keyword.take(opts, [:complete, :sync]))
    wm = if opts[:wm_burst], do: elem(until!(wm, 0x182A), 1), else: wm
    entry |> Map.merge(created) |> Map.merge(%{wm: wm, wm_handle: wm_handle, port: port})
  end

  defp handle!(bodies) do
    assert <<0x02, 0x18, handle::little-16, _::binary>> = Enum.find(bodies, &match?(<<0x02, 0x18, _::binary>>, &1))
    handle
  end

  # the bodies up to and including the first one with the opcode
  defp until!(client, opcode, acc \\ []) do
    case TestClient.recv_raw(client) do
      {:ok, <<0x04, 0x18, _::binary>> = body, _client} -> flunk("map login refused: #{inspect(body)}")
      {:ok, <<^opcode::little-16, _::binary>> = body, client} -> {Enum.reverse([body | acc]), client}
      {:ok, body, client} -> until!(client, opcode, [body | acc])
      {:error, reason} -> flunk("opcode #{inspect(opcode, base: :hex)} not received: #{reason}")
    end
  end

  defp send!(client, body) when is_binary(body) do
    {:ok, client} = TestClient.send_raw(client, body)
    client
  end

  defp send!(client, packet) do
    {:ok, client} = TestClient.send_packet(client, packet)
    client
  end

  defp recv!(client, body) do
    assert {:ok, ^body, client} = TestClient.recv_raw(client)
    client
  end
end
