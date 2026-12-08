defmodule Zone.Flow do
  @moduledoc """
  The shape of a flow module of the Zone connection (rule: `docs/technical/flow-modules.md`): one request of the
  client with its check of the packet (`packet/2`, pure), its effect (`perform/1`, impure, in the connection
  process) and its answer (`result/2`, pure). `Zone.Handler` dispatches to the three functions and holds nothing
  else of the flow. `Zone.Link` (map change), `Zone.GmCommand` (GM commands) and
  `Zone.NpcMenu` (NPC menu and the open NPC) are the flows built.

  `packet/2` gets a state whose step the handler's dispatch clause has checked and returns the new state and the
  effects of `Net.Handler`, among them `{:perform, {tag, request}}`. `perform/1` runs the request in the connection
  process and returns the flow's `t:result/0`, or `{:error, :map_lost}` when it found the map instance dead: the
  handler answers that one itself (one close, `map instance lost`) and `result/2` never receives it. `result/2` turns
  every other result into the new state and the effects. The request and result types are the flow's own
  `t:request/0` and `t:result/0`.
  """

  @type effects :: [Net.Handler.effect()]

  @callback packet(state :: Zone.Handler.t(), packet :: struct()) :: {Zone.Handler.t(), effects()}
  @callback perform(request :: term()) :: term()
  @callback result(state :: Zone.Handler.t(), result :: term()) :: {Zone.Handler.t(), effects()}
end
