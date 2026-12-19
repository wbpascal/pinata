defmodule Replay.Failure do
  @moduledoc "Why a replay failed; `message` is the full text to print."

  @enforce_keys [:kind, :conn, :index, :opcode, :message]
  defstruct [:kind, :conn, :index, :opcode, :message]

  @type t :: %__MODULE__{
          kind: :mismatch | :unexpected | :missing | :extra | :handle,
          conn: String.t(),
          index: non_neg_integer(),
          opcode: 0..0xFFFF,
          message: String.t()
        }
end

defmodule Replay do
  @moduledoc """
  The replay harness (ADR 0008, `docs/technical/testing.md`): plays a transcript against listeners and compares
  the server packets byte for byte per connection.

  Options: `stop:` (required, a packet index, `:end` or `{:cut, seconds, reason}`: a replay cut, the lines at or after
  `seconds` after the transcript's `start` are not played, the reason is a non-empty line of text), `endpoints:` (required, connection kind to `{host, port}`),
  `masks:` and `handles:` (per-test additions to `Replay.Masks`), `close_after:` (packet indices; the harness closes
  the connection of that packet right after it, as the client did; the transcript holds no TCP close), `sync_after:`
  (packet indices; a heartbeat round trip after each, so the server has handled the packet before the clock moves
  on), `before:` (a map of packet index to a zero-arity function that runs before the harness sends that client
  packet; for state a later issue's packets would create), `timeout:` (ms to wait for a packet, 2000),
  `deferrals:` (per-test additions to `Replay.Deferrals`), `map_names:` (`{module, path}` of server packets that carry
  the map name, added to `Replay.Masks.map_names/0`), `tick_offset:` (ms, 0 or more, added to the first tick of a
  train, see `TestClock`), `timer_offsets:` (a map of a timer message to ms, negative allowed: in place of
  `tick_offset:` for the first timer of a train with that message; for a timer whose phase differs from the
  original's, such as the per-minute expiry check), `drop_after:` (packet indices; the harness kills the server
  side of that connection after the packet, once that process has ended the callback it is in, and expects the
  connection to close) and `late_ms:` (ms, default 0: how far the clock may run ahead of a Zone server line that
  has not arrived).

  The test clock is moved to the time of every transcript line on every node of the topology
  (`Replay.Topology.all/3`); due ticks (`Clock.send_after/3`) fire in order. At the end, whether the replay passed,
  failed or raised, the harness closes the sockets it opened itself and waits until the server-side connection process
  of each has ended, under the test clock (other sockets of the caller and other connections of the server are left
  alone; a process still running after 3 s fails a replay that passed), and only then restores the clock source and
  delivers the pending timers (`TestClock.reset/0`). Malformed offsets raise before the clock source is switched. The
  clock never runs backwards: a line with a time below the clock leaves it where it is. With `late_ms:` a server line
  of a `zone#` connection whose packet has not arrived gets a heartbeat round trip, then the clock moves on in steps
  of at most 100 ms and a round trip after each, until the packet is there or the clock ran `late_ms` ahead
  (tick-driven packets whose ticks the original ran a little later than the capture's line). The same wait runs again
  after a packet of an `:extra` deferral was dropped at that line. After every client packet of a Zone connection
  (except a client `0x0804`) the harness runs a heartbeat round trip; the server packets it reads are buffered and
  compared at their own transcript lines. After the built packet of an `:instead` deferral (on any connection kind)
  the harness runs a strict heartbeat round trip and drops the server packets it reads: the replacement's own answers
  are not compared. Before the client packet of an `:added` deferral the harness runs a strict heartbeat round trip on
  that connection; a server packet read in it that no `:extra` deferral drops is an `:extra` failure, so the added
  line can only be matched by an answer to that client packet. The added lines themselves move no clock, also not
  through `late_ms:`, and run no `before:` of the client packet's index; `close_after:` and `drop_after:` on that
  index raise `ArgumentError`, the answer could not be read after the close.

  `unsent/3` and `assert_sent/3` check that no client packet of an opcode list is taken out or replaced by a
  deferral.
  """

  alias Replay.Failure
  alias Replay.Masks
  alias Replay.Transcript

  # ADR 0008: heartbeat (0x0804) and game time (0x080E) are sent by timers, not by the replayed actions. The server
  # time 0x0849 is sent every full minute; the capture shows it 4 ms before the minute, so no injected clock can place
  # it. Its first-join copy in the WorldManager burst is checked by test/map_entry_test.exs.
  @timer_driven [0x0804, 0x080E, 0x0849]

  @opcodes_path Path.expand("../fixtures/opcodes.json", __DIR__)

  @doc "The timer-driven opcodes the harness drops wherever they arrive; no line of them is compared."
  @spec timer_driven() :: [0..0xFFFF]
  def timer_driven, do: @timer_driven

  @doc "Replays a transcript; the first failure is returned."
  @spec run(Transcript.t(), keyword()) :: :ok | {:error, Failure.t()}
  def run(%Transcript{} = transcript, opts) do
    opts =
      Keyword.validate!(opts, [
        :stop,
        :endpoints,
        masks: [],
        handles: [],
        close_after: [],
        sync_after: [],
        before: %{},
        timeout: 2000,
        deferrals: [],
        map_names: [],
        tick_offset: 0,
        timer_offsets: %{},
        drop_after: [],
        late_ms: 0
      ])

    masks = Masks.global() ++ port_masks(opts[:endpoints]) ++ opts[:masks]
    handles = Masks.handles() ++ opts[:handles]
    :ok = Masks.validate!(masks)
    :ok = Masks.validate!(handles)

    deferrals = Replay.Deferrals.global() ++ opts[:deferrals]
    :ok = Replay.Deferrals.validate!(deferrals, transcript.packets)
    masks = masks ++ for({:payload, mod, path, _m, reason} <- deferrals, path != :all, do: {mod, path, reason})
    payload_all = for {:payload, mod, :all, _m, _r} <- deferrals, into: MapSet.new(), do: mod.opcode()
    extra = for {:extra, mod, _m, _r} <- deferrals, into: MapSet.new(), do: mod.opcode()
    at = for {:payload, indices, mod, path, _m, _r} <- deferrals, do: {MapSet.new(indices), mod, path}
    added = for {:added, client, _packet, _m, _r} <- deferrals, into: MapSet.new(), do: client
    :ok = open_after_added!(added, opts[:close_after] ++ opts[:drop_after])

    packets = transcript.packets |> Enum.filter(&played?(&1, Keyword.fetch!(opts, :stop), transcript.start))
    packets = Replay.Deferrals.apply(packets, deferrals, Masks.map_names() ++ opts[:map_names])

    ctx = %{
      capture: transcript.capture,
      endpoints: Keyword.fetch!(opts, :endpoints),
      masks: masks,
      handles: handles,
      close_after: opts[:close_after],
      sync_after: opts[:sync_after],
      before: opts[:before],
      timeout: opts[:timeout],
      drop_after: opts[:drop_after],
      late_ms: opts[:late_ms],
      payload_all: payload_all,
      payload_at: at,
      extra: extra,
      added: added,
      tracked: {__MODULE__, :tracked, make_ref()}
    }

    :ok = offsets!(opts)
    previous = Application.fetch_env(:pinata, :clock_source)

    try do
      Replay.Topology.all(Application, :put_env, [:pinata, :clock_source, TestClock])
      Replay.Topology.all(TestClock, :tick_offset, [opts[:tick_offset]])
      Replay.Topology.all(TestClock, :timer_offsets, [opts[:timer_offsets]])
      state = %{clients: %{}, order: [], bound: %{}, last: %{}, pending: %{}, clock: 0}
      with {:ok, state} <- walk(packets, state, ctx), do: drain_all(state, ctx)
    catch
      kind, reason ->
        _ended = finish(ctx)
        :erlang.raise(kind, reason, __STACKTRACE__)
    else
      result -> finished(result, finish(ctx))
    after
      case previous do
        {:ok, source} -> Replay.Topology.all(Application, :put_env, [:pinata, :clock_source, source])
        :error -> Replay.Topology.all(Application, :delete_env, [:pinata, :clock_source])
      end

      Replay.Topology.all(TestClock, :reset, [])
    end
  end

  # Before the clock source is switched, so that a malformed offset leaves every node as it was.
  defp offsets!(opts) do
    tick = opts[:tick_offset]
    timers = opts[:timer_offsets]

    if not (is_integer(tick) and tick >= 0),
      do: raise(ArgumentError, "tick_offset: is whole milliseconds, 0 or more, got #{inspect(tick)}")

    if not (is_map(timers) and Enum.all?(timers, fn {_message, ms} -> is_integer(ms) end)),
      do: raise(ArgumentError, "timer_offsets: maps a timer message to whole milliseconds, got #{inspect(timers)}")

    :ok
  end

  # The end of every replay (passed, failed or raised), before the clock source is restored: the harness closes the
  # sockets it opened that are still open and waits until the server-side connection process of every socket it
  # closed has ended, so that no Zone connection saves, or runs a timer that TestClock.reset/0 delivers, under the
  # real clock. Other sockets of the caller and other connections of the server are not touched or waited for.
  defp finish(ctx) do
    for socket <- Map.keys(tracked(ctx).open), do: close_socket(ctx, socket)
    %{ending: ending} = Process.delete(ctx.tracked) || %{ending: []}
    await_ended(ending)
  end

  defp finished(result, :ok), do: result

  defp finished(:ok, {:error, left}),
    do: raise("server connections of the replay are still running: #{inspect(left)}")

  defp finished(result, {:error, _left}), do: result

  # -- the connections of the replay
  #
  # The sockets the harness opened, with the part each connects to, and the server-side connection processes of the
  # ones it closed. They live in the process dictionary under the key of the run, because an exception loses the
  # state of the walk. A process is looked up by both ends of the socket right before the close. A connection the
  # server closed itself has no port left to find it by and needs no wait: Thousand Island runs the handler's
  # terminate (Net.Connection.handle_close/2) before it closes the socket.

  defp tracked(ctx), do: Process.get(ctx.tracked, %{open: %{}, ending: []})

  defp track(ctx, %TestClient{socket: socket}, part) do
    tracked = tracked(ctx)
    Process.put(ctx.tracked, %{tracked | open: Map.put(tracked.open, socket, part)})
    :ok
  end

  defp close_socket(ctx, socket) do
    tracked = tracked(ctx)
    {part, open} = Map.pop(tracked.open, socket)
    ending = if part == nil, do: [], else: server_side(socket, part)
    :ok = :gen_tcp.close(socket)
    Process.put(ctx.tracked, %{tracked | open: open, ending: tracked.ending ++ ending})
    :ok
  end

  # Polls every 20 ms until a real timer of 3 s fires: a count of sleeps would wait longer where the system timer is
  # coarse (Windows), and the clock source is still the test clock.
  defp await_ended(processes) do
    deadline = make_ref()
    timer = Process.send_after(self(), deadline, 3000)
    result = poll_ended(alive(processes), deadline)
    _ = Process.cancel_timer(timer)

    receive do
      ^deadline -> result
    after
      0 -> result
    end
  end

  defp poll_ended([], _deadline), do: :ok

  defp poll_ended(processes, deadline) do
    receive do
      ^deadline -> left(alive(processes))
    after
      20 -> poll_ended(alive(processes), deadline)
    end
  end

  defp left([]), do: :ok
  defp left(alive), do: {:error, Enum.map(alive, &elem(&1, 1))}

  defp alive(processes), do: Enum.filter(processes, fn {call, pid} -> call.(Process, :alive?, [pid]) end)

  # The server-side connection process of an open socket, with the call that reaches its node: the owner of the port
  # that is the other end of the same connection, its peer the socket's own address and port, its own address and
  # port the socket's peer. Port numbers alone are not unique: a connection between the same two port numbers on
  # other addresses (IPv6) is another connection. A dual-stack socket (IPv6, bound to ::) reports an IPv4 end as an
  # IPv4-mapped IPv6 address (::ffff:127.0.0.1), so both ends are compared as IPv4 then (ipv4/1). The test VM first
  # (hand-made listeners live there), then the node of the part; stops at the first match. Four calls per node (a
  # peer runs no harness code): the ports, their info, their peer and own addresses.
  defp server_side(socket, part) do
    with {:ok, local} <- :inet.sockname(socket),
         {:ok, remote} <- :inet.peername(socket) do
      Enum.find_value([&apply/3, &Replay.Topology.call(part, &1, &2, &3)], [], &owned(&1, ipv4(local), ipv4(remote)))
    else
      {:error, _reason} -> []
    end
  end

  # the server-side processes on the node of `call`, each with the call; nil when there is none
  defp owned(call, local, remote) do
    case owners(call, local, remote) do
      [] -> nil
      pids -> Enum.map(pids, &{call, &1})
    end
  end

  defp owners(call, peer, own) do
    ports = call.(Port, :list, [])

    {tcp, owners} =
      ports
      |> Enum.zip(call.(Enum, :map, [ports, &Port.info/1]))
      |> Enum.flat_map(fn
        {port, info} when is_list(info) -> if info[:name] == ~c"tcp_inet", do: [{port, info[:connected]}], else: []
        {_port, nil} -> []
      end)
      |> Enum.unzip()

    peers = call.(Enum, :map, [tcp, &:inet.peername/1])
    names = call.(Enum, :map, [tcp, &:inet.sockname/1])

    for {owner, {:ok, peer_of}, {:ok, own_of}} <- Enum.zip([owners, peers, names]),
        ipv4(peer_of) == peer and ipv4(own_of) == own,
        do: owner
  end

  # An IPv4-mapped IPv6 address (::ffff:0:0/96) is the IPv4 address it carries; every other address stays as it is
  # (:inet.ipv4_mapped_ipv6_address/1 alone would also turn ::1 into 0.0.0.1).
  defp ipv4({{0, 0, 0, 0, 0, 0xFFFF, _high, _low} = mapped, port}), do: {:inet.ipv4_mapped_ipv6_address(mapped), port}
  defp ipv4(address), do: address

  # the answer line of an :added deferral runs after its client packet; a close there would leave nothing to read
  defp open_after_added!(added, closed) do
    case Enum.find(closed, &MapSet.member?(added, &1)) do
      nil ->
        :ok

      index ->
        raise ArgumentError,
              "client packet #{index} has an :added answer and is closed after (close_after:/drop_after:)"
    end
  end

  defp played?(packet, :end, _start), do: packet.index > 0
  defp played?(packet, index, _start) when is_integer(index), do: packet.index <= index

  defp played?(packet, {:cut, seconds, reason}, start) do
    if not (is_binary(reason) and reason != "" and not String.contains?(reason, "\n")),
      do: raise(ArgumentError, "a replay cut needs a reason of one line")

    packet.time - start < seconds * 1_000_000
  end

  # The captures hold the default WorldManager port; the test ports come from the OS and almost never equal it.
  defp port_masks(%{"wm" => {_host, 9110}}), do: []

  defp port_masks(_endpoints),
    do: [
      {Proto.Packets.UserWorldselectAck, :port,
       "the WorldManager of this topology listens on another port than the capture's"}
    ]

  @doc "Like `run/2`; fails the test with the failure message."
  @spec assert_replay(Transcript.t(), keyword()) :: :ok
  def assert_replay(transcript, opts) do
    case run(transcript, opts) do
      :ok -> :ok
      {:error, failure} -> ExUnit.Assertions.flunk(failure.message)
    end
  end

  @doc """
  The indices of the client packets with one of `opcodes` that are not sent as captured: a deferral takes them out
  (`:unsent`, a `:mobs` exclusion) or replaces them (`:instead`). Options as for `run/2`: `deferrals:` (default `[]`),
  `stop:` (default `:end`), `map_names:` (default `[]`). Packets behind the stop point or a replay cut are not counted.
  """
  @spec unsent(Transcript.t(), [0..0xFFFF], keyword()) :: [pos_integer()]
  def unsent(%Transcript{} = transcript, opcodes, opts) do
    opts = Keyword.validate!(opts, deferrals: [], stop: :end, map_names: [])
    played = Enum.filter(transcript.packets, &played?(&1, opts[:stop], transcript.start))
    deferrals = Replay.Deferrals.global() ++ opts[:deferrals]
    :ok = Replay.Deferrals.validate!(deferrals, transcript.packets)
    kept = Replay.Deferrals.apply(played, deferrals, Masks.map_names() ++ opts[:map_names])
    sent = for p <- kept, p.dir == :client, not Map.get(p, :instead, false), into: MapSet.new(), do: p.index

    for p <- played,
        p.dir == :client,
        p.opcode in opcodes,
        not MapSet.member?(sent, p.index),
        do: p.index
  end

  @doc "Fails the test when `unsent/3` is not empty; the message lists each index with its opcode."
  @spec assert_sent(Transcript.t(), [0..0xFFFF], keyword()) :: :ok
  def assert_sent(%Transcript{} = transcript, opcodes, opts) do
    case unsent(transcript, opcodes, opts) do
      [] ->
        :ok

      indices ->
        opcode = Map.new(transcript.packets, &{&1.index, &1.opcode})

        lines =
          for index <- indices, do: "#{index} #{opcode_text(Map.fetch!(opcode, index))}"

        ExUnit.Assertions.flunk(
          Enum.join(["client packets of #{transcript.capture} that a deferral leaves out or replaces:" | lines], "\n")
        )
    end
  end

  # -- walking the packets

  defp walk([], state, _ctx), do: {:ok, state}

  # the built answer of an :added deferral, read at the clock of its client packet: no late_ms wait, so a timer reply
  # of a later time cannot stand in for it
  defp walk([%{added: true} = packet | rest], state, ctx) do
    case received(packet, state, ctx) do
      {:ok, state} -> walk(rest, state, ctx)
      {:error, _failure} = error -> close_all(ctx, error)
    end
  end

  defp walk([packet | rest], state, ctx) do
    time = max(packet.time, state.clock)
    Replay.Topology.all(TestClock, :set, [time])
    state = open(packet, %{state | clock: time}, ctx)
    Map.get(ctx.before, packet.index, fn -> :ok end).()
    state = %{state | last: Map.put(state.last, packet.conn, packet.index)}

    with {:ok, quiet} <- quiet_if_added(state, packet, ctx),
         {:ok, after_step} <- step(packet, quiet, ctx),
         {:ok, after_sync} <- round_trip_if_due(after_step, packet, ctx),
         {:ok, after_drop} <- drop_if_due(close_if_due(after_sync, packet, ctx), packet, ctx) do
      walk(rest, after_drop, ctx)
    else
      {:error, _failure} = error -> close_all(ctx, error)
    end
  end

  # The client packet of an :added deferral: everything the server sent on the connection before it is read, and
  # anything but an :extra packet fails, so that only an answer to this packet can match the added line.
  defp quiet_if_added(state, %{dir: :client} = packet, ctx) do
    if MapSet.member?(ctx.added, packet.index),
      do: with({:ok, state} <- round_trip(state, packet, ctx, true), do: quiet(state, packet, ctx)),
      else: {:ok, state}
  end

  defp quiet_if_added(state, _packet, _ctx), do: {:ok, state}

  defp quiet(state, packet, ctx) do
    {bodies, pending} = Map.pop(state.pending, packet.conn, [])

    case Enum.reject(bodies, fn <<opcode::little-16, _::binary>> -> MapSet.member?(ctx.extra, opcode) end) do
      [] ->
        {:ok, %{state | pending: pending}}

      [<<opcode::little-16, payload::binary>> | _] ->
        lines = ["extra packet: #{opcode_text(opcode)}", "payload: #{hex(payload)}"]
        what = "packet before a client packet whose answer an :added deferral expects"
        {:error, failure(:extra, ctx, %{packet | opcode: opcode}, what, lines)}
    end
  end

  # A heartbeat round trip: the server has handled the packet before the clock moves on. Automatic after every client
  # packet of a Zone connection; `sync_after:` asks for it elsewhere, where the server sends nothing and the replay
  # leaves out the answer of a later issue.
  # The answers of an :instead packet are read and dropped; bodies buffered earlier stay.
  defp round_trip_if_due(state, %{dir: :client, instead: true} = packet, ctx) do
    kept = Map.get(state.pending, packet.conn, [])

    with {:ok, state} <- round_trip(state, packet, ctx, true),
         do: {:ok, %{state | pending: Map.put(state.pending, packet.conn, kept)}}
  end

  defp round_trip_if_due(state, %{dir: :client} = packet, ctx) do
    asked? = packet.index in ctx.sync_after
    zone? = String.starts_with?(packet.conn, "zone#") and packet.opcode != 0x0804

    if asked? or zone?,
      do: round_trip(state, packet, ctx, asked?),
      else: {:ok, state}
  end

  defp round_trip_if_due(state, _packet, _ctx), do: {:ok, state}

  defp round_trip(state, packet, ctx, strict?) do
    client = Map.fetch!(state.clients, packet.conn)

    result =
      case TestClient.send_raw(client, <<0x04, 0x08>>) do
        {:ok, client} -> collect(client, [], ctx.timeout)
        {:error, :closed} -> {:closed, client, []}
      end

    case result do
      {:ok, client, bodies} ->
        {:ok, buffer(state, packet.conn, client, bodies)}

      {:closed, _client, _bodies} when strict? ->
        {:error, failure(:missing, ctx, packet, "the server closed the connection", [])}

      # bodies read before the close (an answer, then a refusal) stay for the transcript lines
      {:closed, client, bodies} ->
        {:ok, buffer(state, packet.conn, client, bodies)}

      {:error, :timeout} ->
        {:error, failure(:missing, ctx, packet, "no answer to the heartbeat", [])}
    end
  end

  defp buffer(state, conn, client, bodies) do
    state = put_client(state, conn, client)
    %{state | pending: Map.update(state.pending, conn, bodies, &(&1 ++ bodies))}
  end

  # reads up to the heartbeat answer; timer-driven bodies are dropped, the others are returned in order
  defp collect(client, bodies, timeout) do
    case TestClient.recv_raw(client, timeout) do
      {:ok, <<0x05, 0x08>>, client} -> {:ok, client, Enum.reverse(bodies)}
      {:ok, <<opcode::little-16, _::binary>>, client} when opcode in @timer_driven -> collect(client, bodies, timeout)
      {:ok, body, client} -> collect(client, [body | bodies], timeout)
      {:error, :closed} -> {:closed, client, Enum.reverse(bodies)}
      {:error, reason} -> {:error, reason}
    end
  end

  # The client closed this connection after the packet; the transcript holds no TCP close.
  defp close_if_due(state, packet, ctx) do
    if packet.index in ctx.close_after do
      :ok = close_socket(ctx, Map.fetch!(state.clients, packet.conn).socket)
      remove(state, packet.conn)
    else
      state
    end
  end

  defp remove(state, conn) do
    %{
      state
      | clients: Map.delete(state.clients, conn),
        order: List.delete(state.order, conn),
        pending: Map.delete(state.pending, conn)
    }
  end

  # The server side of the connection is killed; the client must see the close and nothing else.
  defp drop_if_due(state, packet, ctx) do
    if packet.index in ctx.drop_after and Map.has_key?(state.clients, packet.conn) do
      client = Map.fetch!(state.clients, packet.conn)
      :ok = kill_server_side(client.socket, part(packet.conn))

      with :ok <- read_until_closed(client, packet, ctx) do
        :ok = close_socket(ctx, client.socket)
        {:ok, remove(state, packet.conn)}
      end
    else
      {:ok, state}
    end
  end

  # the server-side connection process (server_side/2) ends the callback it is in, then it is killed
  defp kill_server_side(socket, part) do
    for {call, pid} <- server_side(socket, part) do
      :ok = settle(call, pid)
      call.(Process, :exit, [pid, :kill])
    end

    :ok
  end

  defp part(conn) do
    [kind | _] = String.split(conn, "#")
    Map.fetch!(%{"login" => :login, "wm" => :wm, "zone" => :zone}, kind)
  end

  # The owner ends the callback it is in (all sends of the packet it handles) before it is killed.
  defp settle(call, pid) do
    _ = call.(:sys, :get_state, [pid])
    :ok
  catch
    _kind, _reason -> :ok
  end

  defp read_until_closed(client, packet, ctx) do
    case TestClient.recv_raw(client, ctx.timeout) do
      {:error, :closed} ->
        :ok

      {:error, :timeout} ->
        {:error, failure(:missing, ctx, packet, "the connection was not dropped", [])}

      {:ok, <<opcode::little-16, _::binary>>, client} when opcode in @timer_driven ->
        read_until_closed(client, packet, ctx)

      {:ok, <<opcode::little-16, payload::binary>>, _client} ->
        lines = ["extra packet: #{opcode_text(opcode)}", "payload: #{hex(payload)}"]
        {:error, failure(:extra, ctx, %{packet | opcode: opcode}, "extra packet", lines)}
    end
  end

  defp open(%{conn: conn}, state, ctx) do
    if Map.has_key?(state.clients, conn) do
      state
    else
      [kind | _] = String.split(conn, "#")
      {host, port} = Map.fetch!(ctx.endpoints, kind)
      client = TestClient.connect(host, port)
      :ok = track(ctx, client, part(conn))
      %{state | clients: Map.put(state.clients, conn, client), order: state.order ++ [conn]}
    end
  end

  # a payload deferral of the whole packet: accepted without comparison, no handle binding
  defp compared(packet, received, state, ctx) do
    if MapSet.member?(ctx.payload_all, packet.opcode) or
         Enum.any?(ctx.payload_at, fn {at, mod, path} ->
           path == :all and packet.index in at and mod.opcode() == packet.opcode
         end) do
      {:ok, state}
    else
      with {:ok, bound} <- compare(packet, received, state.bound, ctx), do: {:ok, %{state | bound: bound}}
    end
  end

  defp step(%{dir: :server, opcode: opcode}, state, _ctx) when opcode in @timer_driven, do: {:ok, state}

  defp step(%{dir: :server} = packet, state, ctx) do
    with {:ok, state} <- late(packet, state, ctx, 0), do: received(packet, state, ctx)
  end

  # an :instead packet is sent as built, without the handle rewrite
  defp step(%{dir: :client, instead: true} = packet, state, ctx) do
    with {:ok, client} <- send_or_missing(Map.fetch!(state.clients, packet.conn), packet, packet.payload, ctx),
         do: {:ok, put_client(state, packet.conn, client)}
  end

  defp step(%{dir: :client} = packet, state, ctx) do
    with {:ok, payload} <- rewrite(packet, state.bound, ctx),
         {:ok, client} <-
           send_or_missing(Map.fetch!(state.clients, packet.conn), packet, payload, ctx) do
      {:ok, put_client(state, packet.conn, client)}
    end
  end

  # late_ms: a round trip, then the clock 100 ms on at most, until the packet is there or the clock ran late_ms ahead
  defp late(packet, state, %{late_ms: late_ms} = ctx, waited) do
    # no round trip before the seed has arrived
    zone? = String.starts_with?(packet.conn, "zone#") and Map.fetch!(state.clients, packet.conn).cipher != nil

    if late_ms > 0 and zone? and not pending?(state, packet.conn),
      do: with({:ok, state} <- round_trip(state, packet, ctx, false), do: later(packet, state, ctx, waited)),
      else: {:ok, state}
  end

  defp later(packet, state, ctx, waited) do
    if pending?(state, packet.conn) or waited >= ctx.late_ms do
      {:ok, state}
    else
      step = min(100, ctx.late_ms - waited)
      clock = state.clock + step * 1000
      Replay.Topology.all(TestClock, :set, [clock])
      late(packet, %{state | clock: clock}, ctx, waited + step)
    end
  end

  defp pending?(state, conn), do: Map.get(state.pending, conn, []) != []

  defp received(packet, state, ctx) do
    case take_body(state, packet.conn, ctx.timeout) do
      {:error, reason} ->
        what =
          if reason == :timeout, do: "packet missing (timed out)", else: "packet missing (server closed the connection)"

        {:error, failure(:missing, ctx, packet, what, [])}

      {:ok, <<opcode::little-16, received::binary>>, state} when opcode == packet.opcode ->
        compared(packet, received, state, ctx)

      {:ok, <<opcode::little-16, received::binary>>, state} ->
        # an :extra deferral: the packet is dropped and the line waits for the next one, with its late_ms wait
        # (late/4 did not run while the dropped packet was buffered)
        if MapSet.member?(ctx.extra, opcode),
          do: after_extra(packet, state, ctx),
          else: unexpected(packet, opcode, received, ctx)
    end
  end

  defp after_extra(%{added: true} = packet, state, ctx), do: received(packet, state, ctx)

  defp after_extra(packet, state, ctx) do
    with {:ok, state} <- late(packet, state, ctx, 0), do: received(packet, state, ctx)
  end

  defp unexpected(packet, opcode, received, ctx) do
    lines = [
      "expected: #{opcode_text(packet.opcode)}",
      "received: #{opcode_text(opcode)}",
      "payload: #{hex(received)}"
    ]

    {:error, failure(:unexpected, ctx, packet, "unexpected packet", lines)}
  end

  defp send_or_missing(client, packet, payload, ctx) do
    case TestClient.send_raw(client, <<packet.opcode::little-16, payload::binary>>) do
      {:ok, client} -> {:ok, client}
      {:error, :closed} -> {:error, failure(:missing, ctx, packet, "the server closed the connection", [])}
    end
  end

  defp put_client(state, conn, client), do: %{state | clients: Map.put(state.clients, conn, client)}

  # next body of the connection: the buffered ones of a round trip first, then the socket
  defp take_body(state, conn, timeout) do
    case state.pending do
      %{^conn => [body | rest]} ->
        {:ok, body, %{state | pending: Map.put(state.pending, conn, rest)}}

      %{} ->
        case next_body(Map.fetch!(state.clients, conn), timeout) do
          {:ok, body, client} -> {:ok, body, put_client(state, conn, client)}
          {:error, reason, _client} -> {:error, reason}
        end
    end
  end

  # next body of the connection, timer-driven packets dropped
  defp next_body(client, timeout) do
    case TestClient.recv_raw(client, timeout) do
      {:ok, <<opcode::little-16, _::binary>>, client} when opcode in @timer_driven -> next_body(client, timeout)
      {:ok, body, client} -> {:ok, body, client}
      {:error, reason} -> {:error, reason, client}
    end
  end

  # -- end of the replay: a heartbeat on each connection finds extra packets

  defp drain_all(state, ctx) do
    result =
      Enum.reduce_while(state.order, :ok, fn conn, :ok ->
        client = Map.fetch!(state.clients, conn)
        packet = %{conn: conn, index: Map.fetch!(state.last, conn), opcode: 0x0804}

        with :ok <- drain_pending(Map.get(state.pending, conn, []), packet, ctx),
             :ok <- drain(client, packet, ctx) do
          {:cont, :ok}
        else
          {:error, _failure} = error -> {:halt, error}
        end
      end)

    close_all(ctx, result)
  end

  defp drain_pending([], _packet, _ctx), do: :ok

  defp drain_pending([<<opcode::little-16, payload::binary>> | rest], packet, ctx) do
    if MapSet.member?(ctx.extra, opcode) do
      drain_pending(rest, packet, ctx)
    else
      lines = ["extra packet: #{opcode_text(opcode)}", "payload: #{hex(payload)}"]
      {:error, failure(:extra, ctx, %{packet | opcode: opcode}, "extra packet", lines)}
    end
  end

  defp drain(%TestClient{cipher: nil}, _packet, _ctx), do: :ok

  defp drain(client, packet, ctx) do
    case TestClient.send_raw(client, <<0x04, 0x08>>) do
      {:error, :closed} -> :ok
      {:ok, client} -> read_until_ack(client, packet, ctx)
    end
  end

  defp read_until_ack(client, packet, ctx) do
    case TestClient.recv_raw(client, ctx.timeout) do
      {:ok, <<0x05, 0x08>>, _client} ->
        :ok

      {:ok, <<opcode::little-16, _::binary>>, client} when opcode in @timer_driven ->
        read_until_ack(client, packet, ctx)

      {:ok, <<opcode::little-16, payload::binary>>, client} ->
        # an :extra deferral: the packet is dropped
        if MapSet.member?(ctx.extra, opcode) do
          read_until_ack(client, packet, ctx)
        else
          lines = ["extra packet: #{opcode_text(opcode)}", "payload: #{hex(payload)}"]
          {:error, failure(:extra, ctx, %{packet | opcode: opcode}, "extra packet", lines)}
        end

      {:error, :closed} ->
        :ok

      {:error, :timeout} ->
        {:error, failure(:missing, ctx, packet, "no answer to the end-of-replay heartbeat", [])}
    end
  end

  defp close_all(ctx, result) do
    for socket <- Map.keys(tracked(ctx).open), do: close_socket(ctx, socket)
    result
  end

  # -- comparing

  defp compare(packet, received, bound, ctx) do
    expected = packet.payload
    entries = for e <- ctx.masks ++ ctx.handles, elem(e, 0).opcode() == packet.opcode, do: e
    mods = entries |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    handles = for {mod, path, ns, _} <- ctx.handles, mod in mods, do: {mod, path, ns}
    masks = for {mod, path, _} <- ctx.masks, mod in mods, do: {mod, path}

    at =
      for {at, mod, path} <- ctx.payload_at,
          path != :all,
          packet.index in at,
          mod.opcode() == packet.opcode,
          do: {mod, path}

    mods = Enum.uniq(mods ++ Enum.map(at, &elem(&1, 0)))
    masks = masks ++ at

    if byte_size(expected) == byte_size(received) do
      compare_same_size(packet, received, {masks, handles, mods}, bound, ctx)
    else
      lines = [
        "size: expected #{byte_size(expected)}, got #{byte_size(received)}",
        "expected: #{hex(expected)}",
        "got: #{hex(received)}"
      ]

      {:error, failure(:mismatch, ctx, packet, "byte mismatch", lines)}
    end
  end

  defp compare_same_size(packet, received, {masks, handles, mods}, bound, ctx) do
    with {:ok, bound} <- bind(handles, packet, received, bound, ctx) do
      zeroed = masks ++ for({mod, path, _ns} <- handles, do: {mod, path})
      compare_zeroed(packet, zero(packet.payload, zeroed), zero(received, zeroed), mods, bound, ctx)
    end
  end

  defp compare_zeroed(_packet, same, same, _mods, bound, _ctx), do: {:ok, bound}

  defp compare_zeroed(packet, expected, received, mods, _bound, ctx) do
    lines = diff(mods_or_registry(mods, packet.opcode), expected, received)
    {:error, failure(:mismatch, ctx, packet, "byte mismatch", lines)}
  end

  defp mods_or_registry([mod | _], _opcode), do: {:ok, mod}
  defp mods_or_registry([], opcode), do: Proto.Packets.fetch(opcode)

  defp zero(payload, entries) do
    for {mod, path} <- entries, reduce: payload do
      acc -> Masks.zero(mod, path, acc)
    end
  end

  defp replace(bin, off, size, new) do
    <<pre::binary-size(^off), _::binary-size(^size), post::binary>> = bin
    pre <> new <> post
  end

  defp slice(bin, off, size) do
    off = min(off, byte_size(bin))
    binary_part(bin, off, min(size || byte_size(bin), byte_size(bin) - off))
  end

  defp diff({:ok, mod}, expected, received) do
    lines =
      for {name, off, size, _sub} <- Enum.uniq_by(mod.__packet__().layout, &elem(&1, 1)),
          slice(expected, off, size) != slice(received, off, size) do
        "  #{name}: expected #{hex(slice(expected, off, size))}, got #{hex(slice(received, off, size))}"
      end

    if lines == [], do: diff(:error, expected, received), else: lines
  end

  defp diff(:error, expected, received), do: ["  payload: expected #{hex(expected)}, got #{hex(received)}"]

  # -- handles

  defp bind(handles, packet, received, bound, ctx) do
    ranges =
      for {mod, path, ns} <- handles,
          {off, size} <- Masks.ranges(mod, path, packet.payload),
          do: {path, ns, off, size}

    Enum.reduce_while(ranges, {:ok, bound}, fn {path, ns, off, size}, {:ok, bound} ->
      case bind_one(bound, scoped_ns(ns, packet), slice(packet.payload, off, size), slice(received, off, size)) do
        {:ok, bound} ->
          {:cont, {:ok, bound}}

        {:error, text} ->
          {:halt, {:error, failure(:handle, ctx, packet, "handle mismatch", ["  #{path_text(path)}: #{text}"])}}
      end
    end)
  end

  # the namespace :object is bound per map, every other one is global
  defp scoped_ns(:object, packet), do: {:object, packet.scope}
  defp scoped_ns(ns, _packet), do: ns

  # 0xFFFF in a 2-byte :object field is "no object": it must be received as it was captured and binds nothing
  defp bind_one(bound, {:object, _scope}, <<0xFF, 0xFF>> = orig, new) do
    if new == orig, do: {:ok, bound}, else: {:error, "original ffff must stay ffff, got #{hex(new)}"}
  end

  defp bind_one(_bound, {:object, _scope}, orig, <<0xFF, 0xFF>> = new),
    do: {:error, "original #{hex(orig)} must not become ffff, got #{hex(new)}"}

  defp bind_one(bound, ns, orig, new) do
    map = Map.get(bound, ns, %{})

    case Map.fetch(map, orig) do
      {:ok, ^new} -> {:ok, bound}
      {:ok, other} -> {:error, "original #{hex(orig)} is bound to #{hex(other)}, got #{hex(new)}"}
      :error -> bind_new(bound, ns, map, orig, new)
    end
  end

  defp bind_new(bound, ns, map, orig, new) do
    case Enum.find(map, fn {_o, n} -> n == new end) do
      nil -> {:ok, Map.put(bound, ns, Map.put(map, orig, new))}
      {o, _} -> {:error, "received #{hex(new)} is already bound to original #{hex(o)}, not #{hex(orig)}"}
    end
  end

  # replaces the captured handle values of a client packet by the ones of this run
  defp rewrite(packet, bound, ctx) do
    ranges =
      for {mod, path, ns, _} <- ctx.handles,
          mod.opcode() == packet.opcode,
          {off, size} <- Masks.ranges(mod, path, packet.payload),
          do: {path, ns, off, size}

    Enum.reduce_while(ranges, {:ok, packet.payload}, fn {path, ns, off, size}, {:ok, payload} ->
      orig = slice(payload, off, size)

      case bound |> Map.get(scoped_ns(ns, packet), %{}) |> Map.fetch(orig) do
        _ when ns == :object and orig == <<0xFF, 0xFF>> ->
          {:cont, {:ok, payload}}

        {:ok, new} ->
          {:cont, {:ok, replace(payload, off, size, new)}}

        :error ->
          text = "  #{path_text(path)}: the client uses #{hex(orig)}, an identifier the server never sent"
          {:halt, {:error, failure(:handle, ctx, packet, "handle mismatch", [text])}}
      end
    end)
  end

  defp path_text(path), do: path |> List.wrap() |> Enum.join(".")

  # -- messages

  defp failure(kind, ctx, packet, what, lines) do
    message =
      Enum.join(
        [
          "replay of #{ctx.capture} failed: #{what}",
          "connection: #{packet.conn}",
          "packet index: #{packet.index}#{if Map.get(packet, :added, false), do: " (the answer of an :added deferral)"}",
          "opcode: #{opcode_text(packet.opcode)}" | lines
        ],
        "\n"
      )

    %Failure{kind: kind, conn: packet.conn, index: packet.index, opcode: packet.opcode, message: message}
  end

  defp hex(bin), do: Base.encode16(bin, case: :lower)

  defp opcode_text(opcode), do: "#{opcode_hex(opcode)} #{opcode_name(opcode_hex(opcode))}"

  defp opcode_hex(opcode), do: "0x" <> (opcode |> Integer.to_string(16) |> String.pad_leading(4, "0"))

  defp opcode_name(hex) do
    with {:ok, text} <- File.read(@opcodes_path),
         %{"name" => name} when is_binary(name) <- text |> JSON.decode!() |> Enum.find(&(&1["op"] == hex)) do
      name
    else
      _ -> "unknown"
    end
  end
end
