defmodule Replay.HarnessTest do
  # The harness swaps the global clock source, so it cannot run async.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  alias Proto.Packets.MiscHeartbeatAck
  alias Proto.Packets.MiscHeartbeatReq
  alias Proto.Packets.MiscSeedAck
  alias Replay.Failure
  alias Replay.Masks
  alias Replay.Transcript

  defmodule Reply do
    @moduledoc false
    use Proto.Packet, opcode: 0x7F01

    field :code, :u16
    field :token, :u32
    field :handle, :u16
  end

  defmodule Item do
    @moduledoc false
    use Proto.Packet

    field :id, :u16
    field :qty, :u8
  end

  defmodule Box do
    @moduledoc false
    use Proto.Packet, opcode: 0x7F02

    field :head, :u8
    field :inner, Item
    array :items, Item, count: :u8
  end

  defmodule Enter do
    @moduledoc false
    use Proto.Packet, opcode: 0x7F03

    field :map, {:char, 12}
  end

  defmodule Gone do
    @moduledoc false
    use Proto.Packet, opcode: 0x7F04

    field :handle, :u16
  end

  defmodule About do
    @moduledoc false
    use Proto.Packet, opcode: 0x7F05

    field :handle, :u16
  end

  defmodule Stub do
    @moduledoc false
    @behaviour Net.Handler

    @reply %Reply{code: 1, token: 0xDEADBEEF, handle: 7}

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 1}), do: {state, [{:send, @reply}]}
    def handle_packet(state, %MiscSeedAck{seed: 2}), do: {state, [{:send, @reply}, {:send, @reply}]}
    def handle_packet(state, %MiscSeedAck{seed: 3}), do: {state, []}
    def handle_packet(state, %MiscSeedAck{seed: 4}), do: {state, [{:send, %MiscHeartbeatReq{}}, {:send, @reply}]}

    def handle_packet(state, %MiscSeedAck{seed: 5}),
      do: {state, [{:send, %Box{head: 0, inner: %Item{id: 0, qty: 0}, items: []}}, {:send, @reply}]}

    def handle_packet(state, %MiscSeedAck{seed: 6}),
      do: {state, [{:send, @reply}, {:send, %Box{head: 0, inner: %Item{id: 0, qty: 0}, items: []}}]}
  end

  defmodule EchoHandle do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: seed}), do: {state, [{:send, %Reply{code: 1, token: 0, handle: seed}}]}
  end

  defmodule EchoHandlePlusOne do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: seed}),
      do: {state, [{:send, %Reply{code: 1, token: 0, handle: rem(seed + 1, 65_536)}}]}
  end

  # schedules a tick through Clock.send_after/3; each tick sends one reply and schedules the next
  defmodule Ticker do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 1}) do
      Clock.send_after(self(), {:cluster, :tick}, 100)
      {state, []}
    end

    # seed 3: a Box at once, then the ticks of seed 1
    def handle_packet(state, %MiscSeedAck{seed: 3}) do
      Clock.send_after(self(), {:cluster, :tick}, 100)
      {state, [{:send, %Box{head: 0, inner: %Item{id: 0, qty: 0}, items: []}}]}
    end

    # seed 2: a reply whose token is the clock
    def handle_packet(state, %MiscSeedAck{seed: 2}),
      do: {state, [{:send, %Reply{code: 1, token: rem(Clock.system_time(:millisecond), 4_294_967_296), handle: 7}}]}

    @impl Net.Handler
    def handle_info(state, {:cluster, :tick}) do
      Clock.send_after(self(), {:cluster, :tick}, 100)
      {state, [{:send, %Reply{code: 1, token: 0xDEADBEEF, handle: 7}}]}
    end
  end

  # seed 1: a login (the connection joins the session group {:session, 4242}); its end takes 100 ms, as a save, and
  # keeps the clock source it ended under. Seed 3: the same login, an end without a trace. Seed 2: its end takes
  # 4 s. Every seed is answered with one reply.
  defmodule Sessioner do
    @moduledoc false
    @behaviour Net.Handler

    @reply %Reply{code: 1, token: 0xDEADBEEF, handle: 7}

    @impl Net.Handler
    def init(_settings), do: :quiet

    @impl Net.Handler
    def handle_packet(_state, %MiscSeedAck{seed: seed}) when seed in [1, 3] do
      :ok = :pg.join(Cluster.Registry.scope(), {:session, 4242}, self())
      {if(seed == 1, do: :record, else: :quiet), [{:send, @reply}]}
    end

    def handle_packet(_state, %MiscSeedAck{seed: 2}), do: {:slow, [{:send, @reply}]}

    @impl Net.Handler
    def terminate(:record) do
      Process.sleep(100)
      :persistent_term.put({__MODULE__, :ended_under}, Application.fetch_env(:pinata, :clock_source))
      []
    end

    def terminate(:slow) do
      Process.sleep(4000)
      []
    end

    def terminate(:quiet), do: []
  end

  # forwards every message to the test process, an OTP process for TestClock.set/1 to wait for
  defmodule Recorder do
    @moduledoc false
    use GenServer

    @spec start_link(pid()) :: GenServer.on_start()
    def start_link(test), do: GenServer.start_link(__MODULE__, test)

    @impl GenServer
    def init(test), do: {:ok, test}

    @impl GenServer
    def handle_info(message, test) do
      send(test, {:recorded, message})
      {:noreply, test}
    end
  end

  # the token is the clock at the moment the packet is handled
  defmodule Tokener do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 1}),
      do: {state, [{:send, %Reply{code: 1, token: rem(Clock.system_time(:millisecond), 4_294_967_296), handle: 7}}]}
  end

  # answers, then closes on a tick of the test clock: the harness fires it when it moves the clock to the next line,
  # after its heartbeat round trip has read the answer. A close in the same callback, or on a real timer, can leave
  # that heartbeat unread; the server then resets the connection and on Windows the client loses the answer.
  defmodule Refuser do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 1}) do
      Clock.send_after(self(), {:cluster, :bye}, 100)
      {state, [{:send, %Reply{code: 1, token: 0, handle: 7}}]}
    end

    @impl Net.Handler
    def handle_info(state, {:cluster, :bye}), do: {state, [{:close, :info, "bye"}]}
  end

  # a seed of 10, 11 or 12 enters a map; the handle of a later reply depends on the map entered
  defmodule Maps do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{base: 0}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 10}), do: {%{state | base: 100}, [{:send, %Enter{map: "A"}}]}
    def handle_packet(state, %MiscSeedAck{seed: 11}), do: {%{state | base: 200}, [{:send, %Enter{map: "B"}}]}
    def handle_packet(state, %MiscSeedAck{seed: 12}), do: {%{state | base: 300}, [{:send, %Enter{map: "A"}}]}

    def handle_packet(state, %MiscSeedAck{seed: 1}),
      do: {state, [{:send, %Reply{code: 1, token: 0, handle: state.base}}]}
  end

  defmodule ItemPackets do
    @moduledoc false
    @behaviour Net.Handler

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 20}),
      do: {state, [{:send, %Proto.Packets.CharClientItemCmd{count: 0, box: 15, flag: 1, items: <<>>}}]}

    def handle_packet(state, %MiscSeedAck{seed: 21}),
      do: {state, [{:send, %Proto.Packets.ItemSellItemInsertCmd{handle: 0, item_id: 3000, attr: <<1, 0::800>>}}]}

    def handle_packet(state, %MiscSeedAck{seed: 22}),
      do:
        {state,
         [
           {:send,
            %Proto.Packets.MenuOpenstorageCmd{cen: 0, pages: 0x10, page: 2, open_type: 0, count: 0, items: <<0>>}}
         ]}
  end

  # a ground item with the handle 10600, dropped by 9001
  defmodule GroundItems do
    @moduledoc false
    @behaviour Net.Handler

    @item %Proto.Packets.BriefinfoDropeditemCmd{
      handle: 10_600,
      item_id: 3001,
      x: 1,
      y: 2,
      drop_mob_handle: 9001,
      attr: 8
    }

    @impl Net.Handler
    def init(_settings), do: %{}

    @impl Net.Handler
    def handle_packet(state, %MiscSeedAck{seed: 10}), do: {state, [{:send, %Enter{map: "A"}}]}
    def handle_packet(state, %MiscSeedAck{seed: 1}), do: {state, [{:send, @item}]}

    def handle_packet(state, %MiscSeedAck{seed: 2}),
      do: {state, [{:send, %Proto.Packets.BriefinfoItemonfieldCmd{items: [@item]}}]}

    def handle_packet(state, %MiscSeedAck{seed: 3}), do: {state, [{:send, %Proto.Packets.MapLogoutCmd{handle: 10_600}}]}
    def handle_packet(state, %Proto.Packets.ItemPickReq{}), do: {state, []}
  end

  @limits %{max_packets_per_second: 100, max_unsent_bytes: 1_048_576}

  setup do
    on_exit(fn ->
      TestClock.reset()
      :persistent_term.erase({TestClock, :now})
    end)
  end

  defp listen(handler) do
    pid = start_supervised!({Net.Listener, {"Net", handler, 0, %{connection: @limits}}})
    {:ok, {_address, port}} = ThousandIsland.listener_info(pid)
    %{"login" => {~c"127.0.0.1", port}, "zone" => {~c"127.0.0.1", port}}
  end

  # A listener on :: that also accepts IPv4 (dual stack), with the options of Net.Listener otherwise: the server
  # side of an IPv4 connection reports both of its ends as IPv4-mapped IPv6 addresses (::ffff:127.0.0.1).
  defp listen_dual_stack(handler) do
    options = [
      port: 0,
      handler_module: Net.Connection,
      handler_options: %{handler: handler, limits: @limits, settings: %{connection: @limits}, part: "Net"},
      read_timeout: :infinity,
      transport_options: [:inet6, ipv6_v6only: false]
    ]

    {:ok, {_address, port}} = ThousandIsland.listener_info(start_supervised!({ThousandIsland, options}))
    %{"login" => {~c"127.0.0.1", port}, "zone" => {~c"127.0.0.1", port}}
  end

  # one seed line per connection first
  defp transcript(lines, conns \\ ["login#1"]) do
    seeds = for conn <- conns, do: "100.000000 #{conn} S 0x0807 6301\n"
    Transcript.parse!("# transcript of handwritten.pcapng\n# start 100.000000\n" <> Enum.join(seeds) <> lines <> "\n")
  end

  defp run(handler, lines, opts \\ []) do
    {conns, opts} = Keyword.pop(opts, :conns, ["login#1"])
    endpoints = listen(handler)
    Replay.run(transcript(lines, conns), Keyword.merge([stop: :end, endpoints: endpoints, timeout: 200], opts))
  end

  @trigger "100.500000 login#1 C 0x0807 "
  @reply "100.600000 login#1 S 0x7F01 "

  test "pass, and the clock is moved to the capture time of every line, server lines too" do
    assert run(Stub, @trigger <> "0100\n" <> @reply <> "0100efbeadde0700", masks: [{Reply, :token, "test"}]) == :ok
    assert :persistent_term.get({TestClock, :now}) == 100_600_000
    assert TestClock.system_time(:millisecond) == 100_600
  end

  test "byte mismatch names connection, index, opcode and field" do
    lines = @trigger <> "0100\n" <> @reply <> "0200efbeadde0700"

    assert {:error, %Failure{kind: :mismatch, conn: "login#1", index: 3, opcode: 0x7F01, message: message}} =
             run(Stub, lines, masks: [{Reply, :token, "test"}])

    assert message =~ "login#1"
    assert message =~ "packet index: 3"
    assert message =~ "0x7F01"
    assert message =~ "code: expected 0200, got 0100"
  end

  test "a failure on a known opcode shows its name" do
    endpoints = listen(Stub)
    transcript = Transcript.parse!("# transcript of x.pcapng\n# start 100.000000\n100.000000 login#1 S 0x0807 636363\n")

    assert {:error, %Failure{kind: :mismatch, message: message}} =
             Replay.run(transcript, stop: :end, endpoints: endpoints)

    assert message =~ "0x0807 NC_MISC_SEED_ACK"
    assert message =~ "size: expected 3, got 2"
  end

  test "masked field" do
    lines = @trigger <> "0100\n" <> @reply <> "0100aaaaaaaa0700"
    assert {:error, %Failure{kind: :mismatch}} = run(Stub, lines)
    assert run(Stub, lines, masks: [{Reply, :token, "test: random token"}]) == :ok
  end

  test "missing packet" do
    lines = @trigger <> "0300\n" <> @reply <> "0100efbeadde0700"
    assert {:error, %Failure{kind: :missing, index: 3}} = run(Stub, lines)
  end

  test "extra packet, and unexpected packet" do
    lines = @trigger <> "0200\n" <> @reply <> "0100efbeadde0700"
    assert {:error, %Failure{kind: :extra}} = run(Stub, lines)

    more = lines <> "\n100.700000 login#1 S 0x7F02 00"
    assert {:error, %Failure{kind: :unexpected, index: 4}} = run(Stub, more, masks: [{Box, :head, "test"}])
  end

  test "before: the function of an index runs before that client packet is sent" do
    me = self()
    lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"
    before = %{2 => fn -> send(me, :before_2) end, 3 => fn -> send(me, :before_3) end}

    assert run(Stub, lines, masks: [{Reply, :token, "test"}], before: before) == :ok
    assert_received :before_2
    assert_received :before_3
  end

  test "close_after: closes the connection of that packet, so no extra packet is drained" do
    lines = @trigger <> "0200\n" <> @reply <> "0100efbeadde0700"
    assert run(Stub, lines, close_after: [3]) == :ok
  end

  test "sync_after: the heartbeat round trip is consumed and not reported as extra" do
    lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"
    assert run(Stub, lines, sync_after: [1]) == :ok
  end

  test "timer-driven opcodes are dropped and not expected" do
    assert run(Stub, @trigger <> "0400\n" <> @reply <> "0100efbeadde0700") == :ok
    assert run(Stub, "100.100000 login#1 S 0x0804 -") == :ok
  end

  test "stop point" do
    lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700\n100.700000 login#1 S 0x7F01 ffffffffffffffff"
    assert run(Stub, lines, stop: 3) == :ok
    assert {:error, %Failure{index: 4}} = run(Stub, lines)
  end

  describe "ticks" do
    @tick_lines @trigger <> "0100\n" <> @reply <> "0100efbeadde0700\n100.700000 login#1 S 0x7F01 0100efbeadde0700"

    test "a tick scheduled through Clock.send_after fires at its captured time" do
      assert run(Ticker, @tick_lines, sync_after: [2]) == :ok
    end

    test "tick_offset moves the first tick of a train only" do
      assert {:error, %Failure{kind: :missing}} = run(Ticker, @tick_lines, sync_after: [2], tick_offset: 50)

      shifted =
        @trigger <>
          "0100\n100.650000 login#1 S 0x7F01 0100efbeadde0700\n100.750000 login#1 S 0x7F01 0100efbeadde0700"

      assert run(Ticker, shifted, sync_after: [2], tick_offset: 50) == :ok
    end

    test "timer_offsets moves the first timer of a train with that message only, also back" do
      # the first tick 60 ms before the rebuild's (100.6 s), the second one 100 ms after it
      early =
        @trigger <>
          "0100\n100.540000 login#1 S 0x7F01 0100efbeadde0700\n100.640000 login#1 S 0x7F01 0100efbeadde0700"

      assert {:error, %Failure{kind: :missing}} = run(Ticker, early, sync_after: [2])
      assert run(Ticker, early, sync_after: [2], timer_offsets: %{{:cluster, :tick} => -60}) == :ok

      # it replaces tick_offset for its message; another message keeps tick_offset
      assert run(Ticker, early, sync_after: [2], tick_offset: 50, timer_offsets: %{{:cluster, :tick} => -60}) == :ok

      assert {:error, %Failure{kind: :missing}} =
               run(Ticker, early, sync_after: [2], timer_offsets: %{{:cluster, :other} => -60})
    end

    test "a malformed offset raises before the clock source of any node is switched" do
      sources = fn ->
        for part <- [:login, :wm, :zone],
            do: Replay.Topology.call(part, Application, :fetch_env, [:pinata, :clock_source])
      end

      before = sources.()

      assert_raise ArgumentError, ~r/^timer_offsets:/, fn ->
        run(Ticker, @tick_lines, timer_offsets: %{{:cluster, :tick} => "-60"})
      end

      assert_raise ArgumentError, ~r/^tick_offset:/, fn -> run(Ticker, @tick_lines, tick_offset: -1) end
      assert sources.() == before
      assert Application.fetch_env(:pinata, :clock_source) == hd(before)
    end

    test "a timer offset never makes a timer due before the clock" do
      # a timer moved 4 s before the clock is due now, after a timer that was due now before it
      recorder = start_supervised!({Recorder, self()})
      TestClock.set(1_000_000)
      TestClock.timer_offsets(%{back: -5_000})
      TestClock.send_after(recorder, :now, 0)
      TestClock.send_after(recorder, :back, 1000)
      TestClock.set(1_000_000)
      assert_received {:recorded, first}
      assert_received {:recorded, second}
      assert [first, second] == [:now, :back]
    end

    test "late_ms lets the clock run ahead of a Zone line that has not arrived, and never back" do
      # the tick of 100.6 s is captured 50 ms before it
      early = "100.500000 zone#1 C 0x0807 0100\n100.550000 zone#1 S 0x7F01 0100efbeadde0700"
      assert {:error, %Failure{kind: :missing}} = run(Ticker, early, conns: ["zone#1"])
      assert run(Ticker, early, conns: ["zone#1"], late_ms: 100) == :ok

      # the clock ran one step of 100 ms to 100.65 s; a later line at 100.56 s leaves it there: 100 650 ms = 0x0001892a
      back = "\n100.560000 zone#1 C 0x0807 0200\n100.570000 zone#1 S 0x7F01 01002a8901000700"
      assert run(Ticker, early <> back, conns: ["zone#1"], late_ms: 100) == :ok
    end

    test "late_ms also waits for a line that follows a dropped :extra packet" do
      # the Box arrives in the round trip after the client packet; the tick of 100.6 s is captured 50 ms before it
      lines = "100.500000 zone#1 C 0x0807 0300\n100.550000 zone#1 S 0x7F01 0100efbeadde0700"
      extra = [{:extra, Box, 3, "r"}]
      assert {:error, %Failure{kind: :unexpected}} = run(Ticker, lines, conns: ["zone#1"], late_ms: 100)
      assert {:error, %Failure{kind: :missing}} = run(Ticker, lines, conns: ["zone#1"], deferrals: extra)
      assert run(Ticker, lines, conns: ["zone#1"], deferrals: extra, late_ms: 100) == :ok
    end

    test "TestClock.reset delivers the pending timers and erases the offsets" do
      TestClock.tick_offset(5)
      TestClock.timer_offsets(%{late: 5})
      TestClock.send_after(self(), :late, 1000)
      refute_received :late
      assert TestClock.reset() == :ok
      assert_received :late
      assert :persistent_term.get({TestClock, :tick_offset}, nil) == nil
      assert :persistent_term.get({TestClock, :timer_offsets}, nil) == nil
    end
  end

  describe "the end of a replay" do
    setup do
      on_exit(fn -> :persistent_term.erase({Sessioner, :ended_under}) end)
    end

    @joins @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"

    defp ended_under, do: :persistent_term.get({Sessioner, :ended_under}, :running)

    test "the session of a replay that passed ends under the test clock" do
      assert run(Sessioner, @joins) == :ok
      assert ended_under() == {:ok, TestClock}
    end

    test "the session of a replay that failed ends under the test clock" do
      mismatch = @trigger <> "0100\n" <> @reply <> "0100aaaaaaaa0700"
      assert {:error, %Failure{kind: :mismatch}} = run(Sessioner, mismatch)
      assert ended_under() == {:ok, TestClock}
    end

    test "after an exception the replay's sockets are closed and its session ends under the test clock" do
      # the reply (3) shows that the server has joined the session; the hook of the next client packet raises
      lines = @joins <> "\n100.700000 login#1 C 0x0807 0300"
      hook = %{4 => fn -> raise "hook" end}
      assert_raise RuntimeError, "hook", fn -> run(Sessioner, lines, before: hook) end
      assert ended_under() == {:ok, TestClock}
    end

    @tag :dual_stack
    test "the session of a replay through a dual-stack listener ends under the test clock" do
      assert run(Sessioner, @joins, endpoints: listen_dual_stack(Sessioner)) == :ok
      assert ended_under() == {:ok, TestClock}
    end

    test "a listener that a before: hook opens stays open" do
      hook = %{2 => fn -> send(self(), {:listener, :gen_tcp.listen(0, [:binary])}) end}
      assert run(Sessioner, @joins, before: hook) == :ok
      assert_received {:listener, {:ok, listener}}
      assert {:ok, _address} = :inet.sockname(listener)
      :ok = :gen_tcp.close(listener)
    end

    test "a client of the caller that logs in during the replay is neither waited for nor closed" do
      %{"login" => {host, port}} = endpoints = listen(Sessioner)
      {:ok, _seed, other} = host |> TestClient.connect(port) |> TestClient.recv_raw()

      # the login of the other client (seed 3) on the same server, after the replay has started, before its own (2)
      login = fn ->
        {:ok, other} = TestClient.send_raw(other, <<0x07, 0x08, 3, 0>>)
        {:ok, _reply, _other} = TestClient.recv_raw(other)
        :ok
      end

      assert run(Sessioner, @joins, endpoints: endpoints, before: %{2 => login}) == :ok
      assert ended_under() == {:ok, TestClock}
      assert {:ok, _address} = :inet.peername(other.socket)
      TestClient.close(other)
    end

    test "a connection of the caller between the same port numbers on other addresses is neither waited for nor closed" do
      %{"login" => {_host, port}} = endpoints = listen(Sessioner)
      hook = %{2 => fn -> send(self(), {:twin, twin(port)}) end}
      assert run(Sessioner, @joins, endpoints: endpoints, before: hook) == :ok
      assert_received {:twin, {listener, client, accepted}}
      assert ended_under() == {:ok, TestClock}
      assert {:ok, _address} = :inet.peername(accepted)
      Enum.each([accepted, client, listener], &:gen_tcp.close/1)
    end

    # An IPv6 connection of the test process between the same two port numbers as the replay's open connection to
    # `server_port` (127.0.0.1): its accepted end has the peer port and the own port of the replay's server side.
    defp twin(server_port) do
      [local_port] =
        for socket <- Port.list(),
            Port.info(socket, :connected) == {:connected, self()},
            Port.info(socket, :name) == {:name, ~c"tcp_inet"},
            match?({:ok, {{127, 0, 0, 1}, ^server_port}}, :inet.peername(socket)),
            {:ok, {_address, port}} <- [:inet.sockname(socket)],
            do: port

      loopback = {0, 0, 0, 0, 0, 0, 0, 1}
      {:ok, listener} = :gen_tcp.listen(server_port, [:inet6, :binary, ip: loopback, active: false])
      # with ip: the bind is on ::1 alone; on :: (dual stack) the port would be taken by the replay's IPv4 socket
      options = [:inet6, :binary, ip: loopback, port: local_port, active: false]
      {:ok, client} = :gen_tcp.connect(loopback, server_port, options)
      {:ok, accepted} = :gen_tcp.accept(listener, 1000)
      {listener, client, accepted}
    end

    test "a server connection of a passed replay whose end takes over 3 s fails it" do
      lines = @trigger <> "0200\n" <> @reply <> "0100efbeadde0700"

      assert_raise RuntimeError, ~r/^server connections of the replay are still running/, fn ->
        run(Sessioner, lines)
      end
    end
  end

  describe "zone" do
    test "a heartbeat round trip follows every client packet, the answer is buffered, the clock stays" do
      # 100 500 ms = 0x00018894 little-endian
      lines = "100.500000 zone#1 C 0x0807 0100\n100.900000 zone#1 S 0x7F01 010094880100" <> "0700"
      assert run(Tokener, lines, conns: ["zone#1"]) == :ok
    end

    test "an answer followed by a close by the server is a transcript line and the close ends the replay" do
      lines = "100.500000 zone#1 C 0x0807 0100\n100.900000 zone#1 S 0x7F01 0100000000000700"
      log = TestLog.capture(fn -> assert run(Refuser, lines, conns: ["zone#1"]) == :ok end)
      assert log =~ "[info] Net: connection closed: bye, peer 127.0.0.1:"
    end

    test "a buffered answer nobody expects is an extra packet at the end" do
      lines = "100.500000 zone#1 C 0x0807 0100"
      assert {:error, %Failure{kind: :extra}} = run(Tokener, lines, conns: ["zone#1"])
    end
  end

  describe "handle scope per map" do
    @enter_a "41" <> String.duplicate("00", 11)
    @enter_b "42" <> String.duplicate("00", 11)
    @opts [map_names: [{Enter, :map}], conns: ["zone#1", "zone#2"]]

    # seed 0a00 enters map A, 0b00 map B, 0c00 map A again
    defp scope_lines(first, second) do
      enter = %{"0a00" => @enter_a, "0b00" => @enter_b, "0c00" => @enter_a}

      """
      100.100000 zone#1 C 0x0807 #{first}
      100.110000 zone#1 S 0x7F03 #{enter[first]}
      100.200000 zone#2 C 0x0807 #{second}
      100.210000 zone#2 S 0x7F03 #{enter[second]}
      100.300000 zone#1 C 0x0807 0100
      100.310000 zone#1 S 0x7F01 0100000000000500
      100.400000 zone#2 C 0x0807 0100
      100.410000 zone#2 S 0x7F01 0100000000000500
      """
      |> String.trim()
    end

    test "two clients in different maps share captured handles with different received values" do
      handles = [{Reply, :handle, :object, "test"}]
      assert run(Maps, scope_lines("0a00", "0b00"), [handles: handles] ++ @opts) == :ok
    end

    test "two clients in the same map must agree" do
      handles = [{Reply, :handle, :object, "test"}]

      assert {:error, %Failure{kind: :handle, conn: "zone#2"}} =
               run(Maps, scope_lines("0a00", "0c00"), [handles: handles] ++ @opts)
    end

    test "another namespace is global" do
      handles = [{Reply, :handle, :other, "test"}]

      assert {:error, %Failure{kind: :handle}} =
               run(Maps, scope_lines("0a00", "0b00"), [handles: handles] ++ @opts)
    end
  end

  describe "0xFFFF" do
    @ffff [{Reply, :handle, :object, "test"}, {MiscSeedAck, :seed, :object, "test"}]

    test "passes unmapped, next to a bound handle" do
      lines = """
      100.500000 login#1 C 0x0807 ffff
      100.510000 login#1 S 0x7F01 010000000000ffff
      100.520000 login#1 C 0x0807 6301
      100.530000 login#1 S 0x7F01 0100000000006301
      100.540000 login#1 C 0x0807 ffff
      100.550000 login#1 S 0x7F01 010000000000ffff
      """

      assert run(EchoHandle, String.trim(lines), handles: @ffff) == :ok
    end

    test "captured ffff received as another value fails" do
      lines = "100.500000 login#1 C 0x0807 6301\n100.510000 login#1 S 0x7F01 010000000000ffff"
      assert {:error, %Failure{kind: :handle, message: message}} = run(EchoHandle, lines, handles: @ffff)
      assert message =~ "ffff must stay ffff"
    end
  end

  describe "handle map" do
    @handles [{MiscSeedAck, :seed, :h, "test"}, {Reply, :handle, :h, "test"}]
    @lines "100.500000 login#1 C 0x0807 6301\n" <> @reply <> "0100000000006301"

    test "consistent, and the client packet is rewritten" do
      assert run(EchoHandle, @lines, handles: @handles) == :ok
    end

    test "inconsistent" do
      assert {:error, %Failure{kind: :handle, message: message}} = run(EchoHandlePlusOne, @lines, handles: @handles)
      assert message =~ "handle: original 6301 is bound to"
    end

    test "a client identifier the server never sent" do
      lines = "100.500000 login#1 C 0x0807 6302\n"
      handles = [{Reply, :handle, :h, "test"}, {MiscSeedAck, :seed, :h, "test"}]
      assert {:error, %Failure{kind: :handle}} = run(EchoHandle, lines, handles: handles, masks: [])
    end
  end

  describe "deferrals" do
    @good @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"

    test "payload of the whole packet: any size, but the opcode still counts" do
      lines = @trigger <> "0100\n" <> @reply <> "0100"
      assert {:error, %Failure{kind: :mismatch}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:payload, Reply, :all, 3, "r"}]) == :ok

      other = @trigger <> "0100\n100.600000 login#1 S 0x7F02 00"

      assert {:error, %Failure{kind: :unexpected}} =
               run(Stub, other, deferrals: [{:payload, Reply, :all, 3, "r"}])
    end

    test "payload of a field acts like a mask" do
      lines = @trigger <> "0100\n" <> @reply <> "0100aaaaaaaa0700"
      assert {:error, %Failure{kind: :mismatch}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:payload, Reply, :token, 4, "r"}]) == :ok
    end

    test "payload by index: a field or the payload of those server packets only" do
      lines = @trigger <> "0100\n" <> @reply <> "0100aaaaaaaa0700"
      assert run(Stub, lines, deferrals: [{:payload, [3], Reply, :token, 4, "r"}]) == :ok
      assert run(Stub, lines, deferrals: [{:payload, [3], Reply, :all, 4, "r"}]) == :ok

      two = @trigger <> "0200\n" <> @reply <> "0100aaaaaaaa0700\n" <> @reply <> "0100aaaaaaaa0700"
      assert {:error, %Failure{kind: :mismatch}} = run(Stub, two, deferrals: [{:payload, [3], Reply, :token, 4, "r"}])
      assert run(Stub, two, deferrals: [{:payload, [3, 4], Reply, :token, 4, "r"}]) == :ok

      packets = transcript(lines).packets

      assert_raise ArgumentError, ~r/:payload 2 is not a/, fn ->
        Replay.Deferrals.validate!([{:payload, [2], Reply, :token, 4, "r"}], packets)
      end
    end

    test "absent: the packet is taken out of the transcript" do
      lines = @good <> "\n100.700000 login#1 S 0x7F02 00"
      assert {:error, %Failure{kind: :missing}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:absent, Box, 4, "r"}]) == :ok
    end

    test "absent by index: only those server packets are taken out" do
      lines = @good <> "\n100.700000 login#1 S 0x7F02 00\n100.800000 login#1 S 0x7F02 00"
      assert {:error, %Failure{kind: :missing}} = run(Stub, lines, deferrals: [{:absent, [4], 4, "r"}])
      assert run(Stub, lines, deferrals: [{:absent, [4, 5], 4, "r"}]) == :ok
    end

    test "unsent: a client packet and its answers are left out, the replay continues" do
      lines =
        "100.400000 login#1 C 0x0807 0200\n" <>
          "100.410000 login#1 S 0x7F01 0100efbeadde0700\n100.420000 login#1 S 0x7F01 0100efbeadde0700\n" <> @good

      assert run(Stub, lines, deferrals: [{:unsent, 2, [3, 4], 3, "r"}]) == :ok
    end

    test "extra: a server packet of that module the transcript does not have is dropped" do
      lines = @trigger <> "0500\n" <> @reply <> "0100efbeadde0700"
      assert {:error, %Failure{kind: :unexpected}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:extra, Box, 3, "r"}]) == :ok
    end

    test "extra: a packet of that module read at the end-of-replay check is dropped as well" do
      lines = @trigger <> "0600\n" <> @reply <> "0100efbeadde0700"
      assert {:error, %Failure{kind: :extra}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:extra, Box, 3, "r"}]) == :ok
    end

    test "validation" do
      packets = transcript(@good).packets
      assert Replay.Deferrals.validate!([{:extra, Box, 3, "r"}], packets) == :ok
      assert_raise ArgumentError, ~r/milestone/, fn -> Replay.Deferrals.validate!([{:extra, Box, 0, "r"}], packets) end
      assert_raise ArgumentError, ~r/reason/, fn -> Replay.Deferrals.validate!([{:extra, Box, 3, ""}], packets) end

      assert_raise ArgumentError, ~r/malformed/, fn ->
        Replay.Deferrals.validate!([{:extra, "Box", 3, "r"}], packets)
      end

      assert Replay.Deferrals.validate!([{:absent, Box, 4, "r"}, {:unsent, 2, [3], 3, "r"}], packets) == :ok
      assert_raise ArgumentError, ~r/reason/, fn -> Replay.Deferrals.validate!([{:absent, Box, 4, ""}], packets) end
      assert_raise ArgumentError, ~r/milestone/, fn -> Replay.Deferrals.validate!([{:absent, Box, 0, "r"}], packets) end

      assert_raise ArgumentError, ~r/no field :nope/, fn ->
        Replay.Deferrals.validate!([{:payload, Reply, :nope, 3, "r"}], packets)
      end

      assert_raise ArgumentError, ~r/not a client packet/, fn ->
        Replay.Deferrals.validate!([{:unsent, 1, [3], 3, "r"}], packets)
      end

      assert_raise ArgumentError, ~r/not a server packet/, fn ->
        Replay.Deferrals.validate!([{:unsent, 2, [2], 3, "r"}], packets)
      end

      assert_raise ArgumentError, ~r/:absent 2 is not a server packet/, fn ->
        Replay.Deferrals.validate!([{:absent, [2], 3, "r"}], packets)
      end

      assert_raise ArgumentError, ~r/malformed/, fn -> Replay.Deferrals.validate!([{:bogus, 1}], packets) end
    end
  end

  describe "mob exclusion" do
    @a "41" <> String.duplicate("00", 11)
    @mob_lines """
    100.100000 zone#1 S 0x7F03 #{@a}
    100.110000 zone#1 S 0x7F01 0100000000000a00
    100.120000 zone#1 S 0x7F01 0200000000000b00
    100.130000 zone#1 S 0x7F05 0b00
    100.140000 zone#1 S 0x7F05 0a00
    100.150000 zone#1 C 0x0807 0b00
    100.160000 zone#1 C 0x0807 0a00
    100.170000 zone#1 S 0x7F02 00000000020a0001 0c0002
    100.180000 zone#1 S 0x7F02 00000000020d0002 0e0002
    100.190000 zone#1 S 0x7F04 0b00
    100.200000 zone#1 S 0x7F05 0b00
    100.210000 zone#2 S 0x7F05 0b00
    100.220000 zone#1 S 0x7F04 0a00
    100.230000 zone#1 S 0x7F05 0c00
    """

    defp mobs do
      me = self()

      %{
        appear: [{Reply, :handle, :code}],
        lists: [{Box, :items, :id, :qty, 28}],
        gone: [{Gone, :handle}],
        about: [{About, :handle}, {MiscSeedAck, :seed}],
        npc?: fn map, id ->
          send(me, {:npc, map, id})
          id == 1
        end
      }
    end

    test "per connection, until gone, lists reduced or taken out" do
      lines = String.replace(@mob_lines, " 0c0002", "0c0002") |> String.replace(" 0e0002", "0e0002")
      transcript = transcript(String.trim(lines), ["zone#1", "zone#2"])

      packets =
        Replay.Deferrals.apply(transcript.packets, [{:mobs, mobs(), 3, "r"}], [{Enter, :map}])

      # the seed lines are 1 and 2; NPC appear 4 kept, mob appear 5 out, about 6 out, about of the NPC 7 kept,
      # client on the mob 8 out, on the NPC 9 kept, list 10 reduced, list of mobs 11 out, gone 12 out,
      # about 13 kept again, second connection 14 kept, gone of the NPC 15 kept, about of a listed mob 16 out
      assert Enum.map(packets, & &1.index) == [1, 2, 3, 4, 7, 9, 10, 13, 14, 15]
      assert Enum.find(packets, &(&1.index == 10)).payload == Base.decode16!("00000000010a0001", case: :lower)
      assert Enum.find(packets, &(&1.index == 4)).scope == "A"
      assert Enum.find(packets, &(&1.index == 14)).scope == nil
      assert_received {:npc, "A", 2}
    end

    test "consecutive reduced lists of one connection are cut again into lists of at most max" do
      lines = """
      100.100000 zone#1 S 0x7F03 #{@a}
      100.110000 zone#1 S 0x7F02 00000000020a00010b0002
      100.120000 zone#1 S 0x7F02 00000000030c00010d00010e0002
      """

      mobs = %{mobs() | lists: [{Box, :items, :id, :qty, 2}]}
      transcript = transcript(String.trim(lines), ["zone#1"])
      packets = Replay.Deferrals.apply(transcript.packets, [{:mobs, mobs, 3, "r"}], [{Enter, :map}])

      # [a] and [b, c] become [a, b] and [c], in the places of the two packets
      assert [{3, "00000000020a00010c0001"}, {4, "00000000010d0001"}] =
               for(p <- packets, p.opcode == 0x7F02, do: {p.index, Base.encode16(p.payload, case: :lower)})

      assert_raise ArgumentError, ~r/max/, fn ->
        Replay.Deferrals.validate!(
          [{:mobs, %{mobs | lists: [{Box, :items, :id, :qty, 0}]}, 3, "r"}],
          transcript.packets
        )
      end
    end

    test "end to end through run/2" do
      lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700\n100.650000 login#1 S 0x7F01 0200efbeadde0900"
      assert {:error, %Failure{}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:mobs, mobs(), 3, "r"}]) == :ok
    end
  end

  describe "replay cut" do
    @cut_lines @trigger <> "0100\n" <> @reply <> "0100efbeadde0700\n100.700000 login#1 S 0x7F01 ffffffffffffffff"

    test "lines at or after the seconds are not played" do
      assert {:error, %Failure{index: 4}} = run(Stub, @cut_lines)
      assert run(Stub, @cut_lines, stop: {:cut, 0.65, "the rest needs the map instance"}) == :ok
    end

    test "the reason is one line of text" do
      assert_raise ArgumentError, ~r/reason/, fn -> run(Stub, @cut_lines, stop: {:cut, 0.65, ""}) end
      assert_raise ArgumentError, ~r/reason/, fn -> run(Stub, @cut_lines, stop: {:cut, 0.65, "a\nb"}) end
    end
  end

  describe "drop_after" do
    test "the server side of the connection is killed and the client sees the close" do
      lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"
      assert run(Stub, lines, drop_after: [3]) == :ok
    end

    @tag :dual_stack
    test "the server side of a connection through a dual-stack listener is killed" do
      lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"
      assert run(Stub, lines, drop_after: [3], endpoints: listen_dual_stack(Stub)) == :ok
      assert run(Stub, "", drop_after: [1], endpoints: listen_dual_stack(Stub)) == :ok
    end

    test "a packet the transcript does not hold is an extra packet" do
      lines = @trigger <> "0200\n" <> @reply <> "0100efbeadde0700"
      assert {:error, %Failure{kind: :extra}} = run(Stub, lines, drop_after: [3])
    end

    test "a connection whose remote port equals the client's port is left alone" do
      endpoints = listen(Stub)
      {_host, server_port} = endpoints["login"]
      test = self()
      loopback6 = {0, 0, 0, 0, 0, 0, 0, 1}

      # Before packet 2 the client is connected: listen on its port number over IPv6 and connect a decoy there.
      decoy = fn ->
        [client_port] =
          for port <- Port.list(),
              Port.info(port, :name) == {:name, ~c"tcp_inet"},
              match?({:ok, {_address, ^server_port}}, :inet.peername(port)),
              {:ok, {_address, client_port}} <- [:inet.sockname(port)],
              do: client_port

        {:ok, listener} = :gen_tcp.listen(client_port, [:inet6, active: false, ip: loopback6])

        pid =
          spawn(fn ->
            {:ok, socket} = :gen_tcp.connect(loopback6, client_port, [:inet6, active: false])
            send(test, :decoy_ready)
            receive do: (:stop -> :gen_tcp.close(socket))
          end)

        assert_receive :decoy_ready
        send(test, {:decoy, pid, listener})
        :ok
      end

      lines = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700"
      opts = [stop: :end, endpoints: endpoints, timeout: 200, drop_after: [3], before: %{2 => decoy}]
      assert Replay.run(transcript(lines), opts) == :ok

      assert_received {:decoy, pid, listener}
      assert Process.alive?(pid)
      send(pid, :stop)
      :gen_tcp.close(listener)
    end
  end

  test "bad mask entries raise" do
    assert_raise ArgumentError, ~r/needs a reason/, fn -> Masks.validate!([{Reply, :token, ""}]) end
    assert_raise ArgumentError, ~r/no field :nope/, fn -> Masks.validate!([{Reply, :nope, "reason"}]) end
    assert_raise ArgumentError, fn -> Masks.validate!([{Reply, :token, :h, ""}]) end
    assert Masks.validate!(Masks.global()) == :ok
    assert Enum.all?(Masks.global(), &(elem(&1, 2) != ""))
    assert {MiscSeedAck, :seed, _reason} = List.keyfind(Masks.global(), MiscSeedAck, 0)
  end

  test "mask ranges" do
    box = <<9, 1, 0, 5, 2, 10, 0, 1, 11, 0, 2>>
    assert Box.__packet__().layout == [{:head, 0, 1, nil}, {:inner, 1, 3, Item}, {:items, 4, nil, {:array, Item, 1}}]
    assert Masks.ranges(Box, :head, box) == [{0, 1}]
    assert Masks.ranges(Box, [:inner, :qty], box) == [{3, 1}]
    assert Masks.ranges(Box, [:items, :id], box) == [{5, 2}, {8, 2}]
    assert Masks.ranges(Box, :items, box) == [{4, 7}]
    assert_raise ArgumentError, fn -> Masks.ranges(Box, [:head, :x], box) end
  end

  test "transcript parser" do
    t = Transcript.parse!("# transcript of a.pcapng (format)\n# start 1.000001\n1.000002 wm#1 C 0x080D -\n")
    assert %Transcript{capture: "a", start: 1_000_001, packets: [packet]} = t
    assert packet == %{index: 1, time: 1_000_002, conn: "wm#1", dir: :client, opcode: 0x080D, payload: <<>>}

    assert_raise ArgumentError, ~r/line 3/, fn ->
      Transcript.parse!("# transcript of a.pcapng\n# start 1.000001\nnot a packet\n")
    end

    counts =
      for name <- ~w(26_11_15_login-logout 26_11_15_login-errors 26_11_15_create-char
                     26_11_15_37_login-heartbeat-refusals-delete 26_11_16_37b_char-select-rename-refusals
                     26_11_15_idle_in_world 26_11_15_walk-run-portals 26_11_15_14_second-client-in-sight
                     26_11_16_38_session-loss-kicks-char-select
                     26_11_21_45_walk-sit-emote-stop-shout-whisper-cast-abort
                     26_11_21_52_stale-tutorial-rename-kickout-shn) do
        "transcripts/#{name}.txt" |> Path.expand(__DIR__) |> Transcript.read!() |> Map.fetch!(:packets) |> length()
      end

    assert counts == [26, 44, 30, 122, 495, 208, 1057, 10_954, 2271, 1980, 1149]
  end

  test "the item transcripts parse" do
    counts =
      for name <- ~w(26_11_15_21_items-drop-split-storage-use-shop 26_11_15_21b_purchase-attr-write-fail
                     26_11_15_21c_expired-item 26_11_15_21d_stack-over-maxlot
                     26_11_16_46_items-merge-buyback-refusals 26_11_15_buy-equip-storage-sell
                     26_12_04_53_items-bound-storage-arrange-equip-briefs) do
        "transcripts/#{name}.txt" |> Path.expand(__DIR__) |> Transcript.read!() |> Map.fetch!(:packets) |> length()
      end

    assert counts == [4416, 157, 183, 185, 972, 737, 5444]
  end

  test "test client" do
    {:ok, {_address, port}} =
      ThousandIsland.listener_info(start_supervised!({Net.Listener, {"Net", Stub, 0, %{connection: @limits}}}))

    client = TestClient.connect(~c"127.0.0.1", port)
    assert_raise ArgumentError, fn -> TestClient.send_raw(client, <<0x04, 0x08>>) end
    assert {:ok, %MiscSeedAck{}, client} = TestClient.recv(client)
    assert {:ok, client} = TestClient.send_packet(client, %MiscHeartbeatReq{})
    client = TestClient.expect(client, %MiscHeartbeatAck{})
    assert {:error, :timeout} = TestClient.recv(client, 50)
    assert TestClient.close(client) == :ok
  end

  describe "topology" do
    test "single, multi and others" do
      assert Replay.Topology.mode(nil) == :single
      assert Replay.Topology.mode("single") == :single
      assert Replay.Topology.mode("multi") == :multi
      assert_raise RuntimeError, ~r/PINATA_TEST_TOPOLOGY/, fn -> Replay.Topology.mode("bogus") end
      assert %{"login" => _, "wm" => _, "zone" => _} = Replay.Topology.endpoints()
    end
  end

  describe "instead" do
    defp instead_lines(conn) do
      """
      100.100000 #{conn} C 0x0807 0a00
      100.110000 #{conn} S 0x7F03 410000000000000000000000
      100.200000 #{conn} C 0x0807 0100
      100.210000 #{conn} S 0x7F01 010000000000c800
      """
      |> String.trim()
    end

    test "the built packet is sent, its answers dropped, the captured answers left out" do
      deferral = {:instead, 2, [3], %MiscSeedAck{seed: 11}, 4, "r"}

      for conn <- ["login#1", "zone#1"] do
        assert {:error, %Failure{}} = run(Maps, instead_lines(conn), conns: [conn])
        assert run(Maps, instead_lines(conn), conns: [conn], deferrals: [deferral]) == :ok
      end
    end

    test "validation" do
      packets = transcript(instead_lines("login#1")).packets
      good = {:instead, 2, [3], %MiscSeedAck{seed: 11}, 4, "r"}
      assert Replay.Deferrals.validate!([good], packets) == :ok

      assert_raise ArgumentError, ~r/:instead 3 is not a client packet/, fn ->
        Replay.Deferrals.validate!([put_elem(good, 1, 3)], packets)
      end

      assert_raise ArgumentError, ~r/:instead answer 2 is not a server packet/, fn ->
        Replay.Deferrals.validate!([put_elem(good, 2, [2])], packets)
      end

      for packet <- [:nope, %{}] do
        assert_raise ArgumentError, ~r/needs a packet struct/, fn ->
          Replay.Deferrals.validate!([put_elem(good, 3, packet)], packets)
        end
      end

      assert_raise ArgumentError, ~r/deferred twice/, fn ->
        Replay.Deferrals.validate!([{:unsent, 2, [], 3, "r"}, good], packets)
      end
    end
  end

  describe "added" do
    defp answer, do: %Reply{code: 1, token: 0xDEADBEEF, handle: 7}
    @second "100.700000 login#1 C 0x0807 "

    test "the built answer is inserted after its client packet and compared like a captured line" do
      lines = @trigger <> "0100"
      assert {:error, %Failure{kind: :extra}} = run(Stub, lines)
      assert run(Stub, lines, deferrals: [{:added, 2, answer(), 3, "r"}]) == :ok

      assert {:error, %Failure{kind: :mismatch, index: 2, message: message}} =
               run(Stub, lines, deferrals: [{:added, 2, %{answer() | code: 2}, 3, "r"}])

      assert message =~ "packet index: 2 (the answer of an :added deferral)"

      assert {:error, %Failure{kind: :missing}} =
               run(Stub, @trigger <> "0300", deferrals: [{:added, 2, answer(), 3, "r"}])
    end

    test "a packet that arrived before the client packet cannot stand in for the answer" do
      # seed 2 sends the reply twice: the second one is on the connection before the client packet 4
      early = @trigger <> "0200\n" <> @reply <> "0100efbeadde0700\n" <> @second <> "0300"

      assert {:error, %Failure{kind: :extra, index: 4, message: message}} =
               run(Stub, early, deferrals: [{:added, 4, answer(), 3, "r"}])

      assert message =~ "packet before a client packet whose answer an :added deferral expects"

      quiet = @trigger <> "0100\n" <> @reply <> "0100efbeadde0700\n" <> @second <> "0100"
      assert run(Stub, quiet, deferrals: [{:added, 4, answer(), 3, "r"}]) == :ok

      # seed 6 sends a Box behind the reply: an :extra packet before the client packet is dropped
      boxed = @trigger <> "0600\n" <> @reply <> "0100efbeadde0700\n" <> @second <> "0100"
      assert {:error, %Failure{kind: :extra}} = run(Stub, boxed, deferrals: [{:added, 4, answer(), 3, "r"}])
      assert run(Stub, boxed, deferrals: [{:added, 4, answer(), 3, "r"}, {:extra, Box, 3, "r"}]) == :ok
    end

    test "validation" do
      packets = transcript(@trigger <> "0100\n" <> @reply <> "0100efbeadde0700").packets
      good = {:added, 2, answer(), 3, "r"}
      assert Replay.Deferrals.validate!([good], packets) == :ok

      assert_raise ArgumentError, ~r/:added 3 is not a client packet/, fn ->
        Replay.Deferrals.validate!([put_elem(good, 1, 3)], packets)
      end

      for packet <- [:nope, %{}] do
        assert_raise ArgumentError, ~r/needs a packet struct/, fn ->
          Replay.Deferrals.validate!([put_elem(good, 2, packet)], packets)
        end
      end

      assert_raise ArgumentError, ~r/:added 2 names a client packet that is left out or replaced/, fn ->
        Replay.Deferrals.validate!([{:unsent, 2, [3], 3, "r"}, good], packets)
      end

      # the harness drops a heartbeat wherever it arrives, so a required one would pass without a packet
      assert_raise ArgumentError, ~r/:added 2 names a timer-driven opcode/, fn ->
        Replay.Deferrals.validate!([put_elem(good, 2, %MiscHeartbeatReq{})], packets)
      end
    end

    test "the answer is read at the clock of its client packet, late_ms does not move it" do
      # 2 schedules a tick reply for 100.6 s, the trigger 3 at 100.55 s answers nothing
      lines = "100.500000 zone#1 C 0x0807 0100\n100.550000 zone#1 C 0x0807 0100"
      added = [{:added, 3, answer(), 3, "r"}]

      for late_ms <- [0, 100] do
        assert {:error, %Failure{kind: :missing, index: 3}} =
                 run(Ticker, lines, conns: ["zone#1"], deferrals: added, late_ms: late_ms)
      end
    end

    test "a client packet with :added answers that a :mobs exclusion takes out raises" do
      lines =
        "100.100000 zone#1 S 0x7F03 #{@a}\n100.110000 zone#1 S 0x7F01 0200000000000b00\n100.150000 zone#1 C 0x0807 0b00"

      packets = transcript(lines, ["zone#1"]).packets

      # the seed line is 1; the appear 3 shows the mob 0x0b, the client packet 4 is about it
      assert_raise ArgumentError, ~r/:added 4 names a client packet that a deferral takes out/, fn ->
        Replay.Deferrals.apply(packets, [{:mobs, mobs(), 3, "r"}, {:added, 4, answer(), 3, "r"}], [{Enter, :map}])
      end
    end

    test "added list answers keep their packet borders under :mobs" do
      lines = "100.100000 zone#1 S 0x7F03 #{@a}\n100.150000 zone#1 C 0x0807 0100"
      packets = transcript(lines, ["zone#1"]).packets
      one = %Box{head: 0, inner: %Item{id: 0, qty: 0}, items: [%Item{id: 0x0A, qty: 1}]}
      deferrals = [{:mobs, mobs(), 3, "r"}, {:added, 3, one, 3, "r"}, {:added, 3, one, 3, "r"}]

      assert [{3, "00000000010a0001"}, {3, "00000000010a0001"}] =
               for(
                 p <- Replay.Deferrals.apply(packets, deferrals, [{Enter, :map}]),
                 p.opcode == 0x7F02,
                 do: {p.index, Base.encode16(p.payload, case: :lower)}
               )
    end

    test "a client packet with an :added answer cannot be closed after" do
      for opt <- [:close_after, :drop_after] do
        assert_raise ArgumentError, ~r/client packet 2 has an :added answer and is closed after/, fn ->
          run(Stub, @trigger <> "0100", [{opt, [2]}, deferrals: [{:added, 2, answer(), 3, "r"}]])
        end
      end
    end
  end

  describe "unsent check" do
    @unsent_lines @trigger <>
                    "0100\n" <>
                    @reply <>
                    "0100efbeadde0700\n100.700000 login#1 C 0x0807 0100\n100.800000 login#1 S 0x7F01 0100efbeadde0700"

    test "counts the client packets a deferral takes out or replaces" do
      t = transcript(@unsent_lines)
      assert Replay.unsent(t, [0x0807], []) == []
      assert Replay.unsent(t, [0x0807], deferrals: [{:unsent, 2, [3], 3, "r"}]) == [2]
      assert Replay.unsent(t, [0x0807], deferrals: [{:instead, 4, [5], %MiscSeedAck{seed: 1}, 4, "r"}]) == [4]
      assert Replay.unsent(t, [0x0807], stop: 3, deferrals: [{:unsent, 4, [5], 3, "r"}]) == []
      assert Replay.unsent(t, [0x3009], deferrals: [{:unsent, 2, [3], 3, "r"}]) == []

      assert Replay.assert_sent(t, [0x0807], []) == :ok

      error =
        assert_raise ExUnit.AssertionError, fn ->
          Replay.assert_sent(t, [0x0807], deferrals: [{:unsent, 2, [3], 3, "r"}])
        end

      assert error.message =~ "2 0x0807 NC_MISC_SEED_ACK"
    end
  end

  describe "mask paths" do
    test "ranges, zero and validation of the path forms" do
      assert Masks.ranges(Reply, {:last, 2}, <<0::64>>) == [{6, 2}]
      assert Masks.ranges(Reply, {:from, fn _ -> 3 end}, <<0::64>>) == [{3, 5}]
      assert Masks.ranges(Reply, {:from, fn _ -> 20 end}, <<0::64>>) == [{8, 0}]
      assert Masks.ranges(Reply, {:bits, :handle, 0x0F}, <<0::64>>) == [{6, 2}]
      # ranges behind the end are left out, a range across the end is cut
      assert Masks.ranges(Reply, {:ranges, fn _ -> [{1, 2}, {6, 5}, {8, 1}, {9, 1}] end}, <<0::64>>) == [{1, 2}, {6, 2}]
      assert Masks.ranges(Reply, {:ranges, fn _ -> [] end}, <<0::64>>) == []

      assert Masks.zero(Reply, {:ranges, fn _ -> [{1, 2}, {6, 5}] end}, <<1, 2, 3, 4, 5, 6, 7, 8>>) ==
               <<1, 0, 0, 4, 5, 6, 0, 0>>

      assert Masks.validate!([{Reply, {:ranges, fn _ -> [] end}, "r"}]) == :ok
      assert Masks.zero(Reply, {:last, 2}, <<1, 2, 3, 4, 5, 6, 7, 8>>) == <<1, 2, 3, 4, 5, 6, 0, 0>>

      assert_raise ArgumentError, ~r/one-byte field/, fn -> Masks.zero(Reply, {:bits, :code, 0xFE}, <<0::64>>) end
      assert Masks.zero(Proto.Packets.CharClientItemCmd, {:bits, :flag, 0xFE}, <<0, 9, 0xD7>>) == <<0, 9, 1>>

      assert Masks.validate!([{Proto.Packets.CharClientItemCmd, {:bits, :flag, 0xFE}, "r"}]) == :ok

      for path <- [{:bits, :flag, 0}, {:last, 0}, {:from, :nope}, {:ranges, :nope}, {:other, 1}] do
        assert_raise ArgumentError, fn -> Masks.validate!([{Proto.Packets.CharClientItemCmd, path, "r"}]) end
      end

      assert_raise ArgumentError, ~r/a handle path is a field path/, fn ->
        Masks.validate!([{Reply, {:last, 2}, :object, "r"}])
      end
    end
  end

  describe "item masks" do
    test "0x1047: flag bits 1 to 7 are masked, bit 0 is compared" do
      assert run(ItemPackets, "100.500000 login#1 C 0x0807 1400\n100.600000 login#1 S 0x1047 000fbd") == :ok

      assert {:error, %Failure{kind: :mismatch}} =
               run(ItemPackets, "100.500000 login#1 C 0x0807 1400\n100.600000 login#1 S 0x1047 000fbc")
    end

    test "0x305C: the tail behind the attribute is masked, the handle and the attribute are compared" do
      captured =
        "transcripts/26_11_15_buy-equip-storage-sell.txt"
        |> Path.expand(__DIR__)
        |> File.read!()
        |> String.split("\n")
        |> Enum.at(359)
        |> String.split(" ")
        |> List.last()

      assert "0000b80b01ff0000" <> _ = captured
      assert byte_size(captured) == 210
      line = fn payload -> "100.500000 login#1 C 0x0807 1500\n100.600000 login#1 S 0x305C " <> payload end

      assert run(ItemPackets, line.(captured)) == :ok

      assert {:error, %Failure{kind: :mismatch}} =
               run(ItemPackets, line.(String.replace_prefix(captured, "0000b80b01", "0000b80b02")))

      assert {:error, %Failure{kind: :mismatch}} =
               run(ItemPackets, line.(String.replace_prefix(captured, "0000", "0100")))
    end

    test "0x3C08: the last byte is masked" do
      trigger = "100.500000 login#1 C 0x0807 1600\n100.600000 login#1 S 0x3C08 "
      assert run(ItemPackets, trigger <> "00000000000000001002000064") == :ok
      assert {:error, %Failure{kind: :mismatch}} = run(ItemPackets, trigger <> "00000000000000001003000064")
    end
  end

  describe "ground-item handles" do
    @ground_opts [conns: ["zone#1", "zone#2"], map_names: [{Enter, :map}]]

    defp ground_lines(pick, logout) do
      """
      100.100000 zone#1 C 0x0807 0a00
      100.110000 zone#1 S 0x7F03 410000000000000000000000
      100.200000 zone#2 C 0x0807 0a00
      100.210000 zone#2 S 0x7F03 410000000000000000000000
      100.300000 zone#1 C 0x0807 0100
      100.310000 zone#1 S 0x1C0A 0429b90b0100000002000000471f08
      100.400000 zone#2 C 0x0807 0200
      100.410000 zone#2 S 0x1C0B 010429b90b0100000002000000471f08
      100.500000 zone#2 C 0x3009 #{pick}
      100.600000 zone#1 C 0x0807 0300
      100.610000 zone#1 S 0x1805 #{logout}
      100.700000 zone#2 C 0x0807 0200
      100.710000 zone#2 S 0x1C0B 010429b90b0100000002000000471f08
      """
      |> String.trim()
    end

    test "bound through 0x1C0A, agreed in 0x1C0B and 0x1805, sent back in 0x3009" do
      assert run(GroundItems, ground_lines("0429", "0429"), @ground_opts) == :ok
    end

    test "a client 0x3009 with a handle never shown is a handle failure" do
      assert {:error, %Failure{kind: :handle}} = run(GroundItems, ground_lines("0529", "0429"), @ground_opts)
    end

    test "a 0x1805 whose received handle is bound to another captured one is a handle failure" do
      assert {:error, %Failure{kind: :handle}} = run(GroundItems, ground_lines("0429", "0529"), @ground_opts)
    end

    test "no handle entry for the buy-back handle of 0x305C" do
      refute Enum.any?(Masks.handles(), &(elem(&1, 0).opcode() == 0x305C))
    end

    test "the player of the soul stone broadcasts 0x500B and 0x500C is an object handle" do
      for mod <- [Proto.Packets.SoulstoneHpSomeoneuseCmd, Proto.Packets.SoulstoneSpSomeoneuseCmd] do
        assert Enum.any?(Masks.handles(), &match?({^mod, :player, :object, _reason}, &1))
      end
    end
  end

  test "no stand-in shares its opcode with a registered packet" do
    for mod <- Replay.Unbuilt.all(), do: assert(Proto.Packets.fetch(mod.opcode()) == :error)
  end
end
