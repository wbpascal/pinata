defmodule Zone.Flow do
  @moduledoc """
  The shape of a flow module of the Zone connection (rule: `docs/technical/flow-modules.md`): one request of the
  client with its check of the packet (`packet/2`, pure), its effect (`perform/1`, impure, in the connection
  process) and its answer (`result/2`, pure). `Zone.Handler` dispatches to the three functions and holds nothing
  else of the flow. `Zone.Link` (map change), `Zone.GmCommand` (GM commands), `Zone.NpcMenu` (NPC menu and the open
  NPC), `Zone.Drop` (drop and destroy), `Zone.PickUp` (pick-up), `Zone.SoulStone` (soul stones), `Zone.ShopTrade`
  (merchant trade), `Zone.BuyBack` (buy-back), `Zone.RenameItem` (rename item), `Zone.ItemUse` (item use),
  `Zone.ItemMove` (item moves), `Zone.Arrange` (auto-arrange), `Zone.Equip` (equip and unequip) and `Zone.Storage`
  (account storage) are the flows built.

  `packet/2` gets a state whose step the handler's dispatch clause has checked and returns the new state and the
  effects of `Net.Handler`, among them `{:perform, {tag, request}}`. `perform/1` runs the request in the connection
  process and returns the flow's `t:result/0`, or `{:error, :map_lost}` when it found the map instance dead, or
  `{:error, :map_timeout}` when the map instance did not answer in 5 s: the handler answers both itself (one close,
  `map instance lost`; `map instance did not answer`, after which the leave of `Zone.Handler.terminate/1` saves the
  player) and `result/2` never receives them. `perform/1` of a map change may also return
  `{:error, {:removal_timeout, outcome}}` (`t:Zone.Presence.removal_timeout/0`: the removal got no answer and the
  connection saved the leave itself), which the handler answers as well (the leave line, then
  `map instance did not answer`). `result/2` turns every other result into the new state and the
  effects. The request and result types are the flow's own `t:request/0` and `t:result/0`.

  `Zone.Removal` has the same shape without `packet/2`, because the server starts it (after `0x1803`, and on the
  per-minute timer).
  """

  @type effects :: [Net.Handler.effect()]

  @callback packet(state :: Zone.Handler.t(), packet :: struct()) :: {Zone.Handler.t(), effects()}
  @callback perform(request :: term()) :: term()
  @callback result(state :: Zone.Handler.t(), result :: term()) :: {Zone.Handler.t(), effects()}
end
