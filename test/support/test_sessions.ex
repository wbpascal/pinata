defmodule TestSessions do
  @moduledoc """
  Waits until no session process (`:pg` group `{:session, _}`) is left on the Login, WorldManager and Zone node. A
  Zone connection of the previous test saves while it ends; the factories reuse character ids, so a late save would
  overwrite the next test's character. Every test that empties the accounts table calls `empty_accounts/0`, which
  also empties `game_log`: the log has no foreign key, so it outlives its characters, and later tests get their
  character ids again.
  """

  @doc """
  Waits until no session is left on the test VM and on the nodes of the topology (`Replay.Topology.call/4`; under
  the single topology both are the test VM). The players of `TestDriver.endpoints/0` connect to the test VM, also
  under `PINATA_TEST_TOPOLOGY=multi`, the replay connects to the peers.
  """
  @spec wait_none() :: :ok
  def wait_none do
    :ok = wait_none(&here/4)
    wait_none(&Replay.Topology.call/4)
  end

  @doc """
  Polls every 20 ms, 3 s at most, then raises. `call` runs `(part, module, function, args)` on the node of a part;
  a test with its own `TestPeers` passes a function that calls them.
  """
  @spec wait_none((atom(), module(), atom(), list() -> term())) :: :ok
  def wait_none(call) when is_function(call, 4), do: wait_none(call, 150)

  defp wait_none(call, 0), do: raise("session processes are still running: #{inspect(left(call))}")

  defp wait_none(call, tries) do
    case left(call) do
      [] ->
        :ok

      _left ->
        Process.sleep(20)
        wait_none(call, tries - 1)
    end
  end

  @doc """
  The session processes (`{part, group, pid}`) on the test VM and on the nodes of the topology, each pid once. The
  replay harness takes it before a replay and waits with `wait_ended/1` for the sessions the replay started.
  """
  @spec all() :: [{atom(), term(), pid()}]
  def all, do: Enum.uniq_by(left(&here/4) ++ left(&Replay.Topology.call/4), &elem(&1, 2))

  @doc """
  Polls every 20 ms, 3 s at most, until every session process of `all/0` that is not in `before` has ended; then
  `{:error, left}` with the ones still running. Sessions in `before` are not waited for.
  """
  @spec wait_ended([{atom(), term(), pid()}]) :: :ok | {:error, [{atom(), term(), pid()}]}
  def wait_ended(before) when is_list(before), do: wait_ended(MapSet.new(before, &elem(&1, 2)), 150)

  defp wait_ended(before, tries) do
    case Enum.reject(all(), &MapSet.member?(before, elem(&1, 2))) do
      [] ->
        :ok

      left when tries == 0 ->
        {:error, left}

      _left ->
        Process.sleep(20)
        wait_ended(before, tries - 1)
    end
  end

  @doc """
  Empties the accounts table (characters and items go with their account) after `wait_none/0`. The only place of
  the tests that empties the accounts table (`test/test_sessions_test.exs` checks that): a Zone connection of the
  test before saves while it ends, and a save after the delete finds no row and writes `save at leave failed: ...,
  character not found` into the output of the next test.

  It also empties `game_log`. The game log has no foreign key and so outlives its characters, while character ids
  are used again by later tests: the explicit ids of the setups on both adapters, and on PostgreSQL also the
  sequence ids, because `Factory.character/2` sets the sequence to the highest id present. Without it a test that
  reads `game_log` by character id sees the rows of an earlier test.
  """
  @spec empty_accounts() :: :ok
  def empty_accounts do
    :ok = wait_none()
    _ = Persistence.Repo.active().query!("DELETE FROM accounts")
    _ = Persistence.Repo.active().query!("DELETE FROM game_log")
    :ok
  end

  @doc """
  The `call` of the test VM: the first half of `wait_none/0`, and usable for `wait_none/1` and `count/1`. The
  players of `TestDriver.endpoints/0` connect to the application of the test VM, also under
  `PINATA_TEST_TOPOLOGY=multi`.
  """
  @spec here(atom(), module(), atom(), list()) :: term()
  def here(_part, module, function, args), do: apply(module, function, args)

  @doc "The number of sessions (`:pg` groups `{:session, _}`) that still have a process on one of the three nodes."
  @spec count((atom(), module(), atom(), list() -> term())) :: non_neg_integer()
  def count(call \\ &Replay.Topology.call/4), do: call |> left() |> Enum.uniq_by(&elem(&1, 1)) |> length()

  defp left(call) do
    scope = Cluster.Registry.scope()

    for part <- [:login, :wm, :zone],
        {:session, _} = group <- call.(part, :pg, :which_groups, [scope]),
        pid <- call.(part, :pg, :get_local_members, [scope, group]),
        do: {part, group, pid}
  end
end
