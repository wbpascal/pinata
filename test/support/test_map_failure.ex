defmodule TestMapFailure do
  @moduledoc """
  Test-only stand-in for a map instance that fails between the write and the heal of an item use or a soul stone use
  (`docs/technical/flows/item-use.md`, "A map instance that fails after the write"). A test puts the stand-in into
  the presence of its connection (`%{presence | map: TestMapFailure.start(map, mode)}`).

  The stand-in hands every message on to the map instance, so the read of the live player is answered by the map
  instance itself (a `GenServer` reply goes to the caller named in the message). The first heal (`{:heal, ...}` of
  `Zone.MapInstance.heal/4`, or `{:action, ...}` of `Zone.MapInstance.action/3`) fails:

  - `:silent`: the stand-in suspends the map instance (`:sys.suspend/1`) and then hands the heal on. The map
    instance is alive and has the request in its mailbox, the caller gets `{:error, :map_timeout}` after
    `:map_call_ms`. The test resumes the map instance (`:sys.resume/1`).
  - `:dies`: the stand-in ends without an answer. The process the connection called died during the call, the caller
    gets `{:error, :map_lost}`. The map instance itself stays alive and never sees the heal.
  """

  @type mode :: :silent | :dies

  @spec start(pid(), mode()) :: pid()
  def start(map, mode) when is_pid(map) and mode in [:silent, :dies], do: spawn(fn -> loop(map, mode) end)

  defp loop(map, mode) do
    receive do
      {:"$gen_call", _from, request} = call when elem(request, 0) in [:heal, :action] ->
        fail(map, mode, call)

      message ->
        _ = send(map, message)
        loop(map, mode)
    end
  end

  defp fail(map, :silent, call) do
    :ok = :sys.suspend(map)
    _ = send(map, call)
    loop(map, :silent)
  end

  defp fail(_map, :dies, _call), do: :ok
end
