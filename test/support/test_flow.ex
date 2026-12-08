defmodule TestFlow do
  @moduledoc """
  Runs the effects of a flow module of the Zone connection in the test process, without a socket
  (`docs/technical/flow-modules.md`, "Testing a flow"). `run/1` takes what `packet/2` of a flow returned and carries
  the effects out in order, as `Net.Connection` does: a send is collected, a log effect is written as
  `Zone: <message>, peer flow-test`, a close effect is written as `Zone: connection closed: <reason>, peer flow-test`
  and ends the run, a perform effect goes through `Zone.Handler.perform/1` and `Zone.Handler.handle_info/2` and its
  effects run before the rest. The test process is the connection: the packets a map instance pushes are in its
  mailbox.
  """

  require Logger

  @type run :: %{state: Zone.Handler.t(), sent: [struct()], closed?: boolean()}

  @spec run({Zone.Handler.t(), [Net.Handler.effect()]}) :: run()
  def run({state, effects}), do: effects(effects, state, [])

  defp effects([], state, sent), do: %{state: state, sent: Enum.reverse(sent), closed?: false}

  defp effects([{:close, level, reason} | _], state, sent) do
    Logger.log(level, "Zone: connection closed: #{reason}, peer flow-test")
    %{state: state, sent: Enum.reverse(sent), closed?: true}
  end

  defp effects([{:log, level, message} | rest], state, sent) do
    Logger.log(level, "Zone: #{message}, peer flow-test")
    effects(rest, state, sent)
  end

  defp effects([{:send, packet} | rest], state, sent), do: effects(rest, state, [packet | sent])

  defp effects([{:perform, request} | rest], state, sent) do
    {state, more} = Zone.Handler.handle_info(state, Zone.Handler.perform(request))
    effects(more ++ rest, state, sent)
  end
end
