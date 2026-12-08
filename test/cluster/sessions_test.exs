defmodule Cluster.SessionsTest do
  use ExUnit.Case, async: true

  @reservation %Cluster.Reservation{
    kind: :map_change,
    character_id: 7,
    name: "A",
    map: "RouN",
    node: :a@x,
    x: 1,
    y: 2,
    player: %{}
  }

  test "a reserve answers the leave call of a session that waits for this Zone connection" do
    zone = self()
    test = self()

    session =
      spawn(fn ->
        send(test, {:left, GenServer.call(zone, {:cluster, :leave}, 2_000)})

        receive do
          {:"$gen_call", from, {:cluster, {:reserve, ^zone, _r}}} -> GenServer.reply(from, {:ok, 7})
        end
      end)

    # the stub is blocked in its leave call now
    Process.sleep(50)
    {us, result} = :timer.tc(fn -> Cluster.Sessions.reserve(session, @reservation) end)
    assert {:ok, 7} = result
    assert us < 1_000_000
    assert_received {:left, :ok}
  end

  test "a session that has ended is :no_session and leaves no message behind" do
    session = spawn(fn -> :ok end)
    ref = Process.monitor(session)
    assert_receive {:DOWN, ^ref, :process, _, _}
    assert {:error, :no_session} = Cluster.Sessions.reserve(session, @reservation)
    refute_received _any
  end

  # The session is a plain process that runs the real WorldManager.Handler; the test process is its Zone connection.
  describe "a session process" do
    @parked %{placeholder: :player}

    defp start_session(fields) do
      test = self()

      pid =
        spawn(fn ->
          :ok = Cluster.Sessions.register_handle(fields.handle)
          send(test, {:registered, self()})
          base = %{worlds: [0], world_no: 0, step: :open, user_no: 1}
          session(struct!(WorldManager.Handler, Map.merge(base, fields)))
        end)

      on_exit(fn -> Process.exit(pid, :kill) end)
      assert_receive {:registered, ^pid}
      pid
    end

    # what Net.Connection does for a WorldManager session, without the socket; effects are dropped
    defp session(state) do
      receive do
        {:"$gen_call", from, {:cluster, request}} ->
          {reply, state, _effects} = WorldManager.Handler.handle_call(state, request)
          GenServer.reply(from, reply)
          session(state)

        # 0x0C18 {1}: the session waits for its Zone connection (WorldManager.Handler.perform/1)
        {:leave_world, test, zone} ->
          send(test, :leaving)

          {state, _effects} =
            WorldManager.Handler.handle_info(state, WorldManager.Handler.perform({:leave_world, zone}))

          session(state)

        {:state, test} ->
          send(test, {:state, state})
          session(state)
      end
    end

    defp state(session) do
      send(session, {:state, self()})
      assert_receive {:state, state}
      state
    end

    defp map_change(name), do: Cluster.Reservation.map_change(7, name, "RouVal01", {13_658, 7812}, node(), @parked)

    test "park: the reserve is accepted and answers the session handle" do
      h = 0xFF01
      name = "Park1"
      session = start_session(%{character: name, handle: h, zone: self()})

      assert {:ok, ^h} = Cluster.Sessions.reserve(session, map_change(name))

      assert %{reservation: %Cluster.Reservation{kind: :map_change, name: ^name, node: n}, zone: :none} =
               state(session)

      assert n == node()
    end

    test "redeem: the entry struct carries the parked player" do
      h = 0xFF02
      name = "Redeem1"
      parked = @parked
      session = start_session(%{character: name, handle: h, zone: self()})
      assert {:ok, ^h} = Cluster.Sessions.reserve(session, map_change(name))

      assert {:ok, ^session,
              %Cluster.Reservation.Entry{
                kind: :map_change,
                world_no: 0,
                user_no: 1,
                character_id: 7,
                name: ^name,
                map: "RouVal01",
                x: 13_658,
                y: 7812,
                player: ^parked
              }} = Cluster.Sessions.redeem(h, name)

      assert %{reservation: :none} = state(session)
    end

    test "redeem twice: the second redeem finds no ticket" do
      h = 0xFF03
      name = "Twice1"
      session = start_session(%{character: name, handle: h, zone: self()})
      assert {:ok, ^h} = Cluster.Sessions.reserve(session, map_change(name))
      assert {:ok, ^session, %Cluster.Reservation.Entry{}} = Cluster.Sessions.redeem(h, name)
      assert {:error, :no_ticket} = Cluster.Sessions.redeem(h, name)
    end

    test "redeem of a first entry: another character is refused, the ticket works once" do
      h = 0xFF04
      name = "First1"
      session = start_session(%{handle: h, reservation: Cluster.Reservation.first_entry(7, name, "RouN", node())})

      assert {:error, :wrong_character} = Cluster.Sessions.redeem(h, "Other")

      assert {:ok, ^session,
              %Cluster.Reservation.Entry{
                kind: :first_entry,
                character_id: 7,
                map: "RouN",
                x: :none,
                y: :none,
                player: :none
              }} = Cluster.Sessions.redeem(h, name)

      assert {:error, :no_ticket} = Cluster.Sessions.redeem(h, name)
    end

    test "a leave during a reservation: the leave is answered, the reserve refused, no reservation kept" do
      h = 0xFF05
      name = "Leave1"
      session = start_session(%{character: name, handle: h, zone: self()})

      send(session, {:leave_world, self(), self()})
      assert_receive :leaving
      {us, result} = :timer.tc(fn -> Cluster.Sessions.reserve(session, map_change(name)) end)
      assert result == {:error, :no_session}
      assert us < 1_000_000

      assert %{zone: :none, reservation: :none} = state(session)
      assert {:error, :no_ticket} = Cluster.Sessions.redeem(h, name)
      refute_received _any
    end
  end
end
