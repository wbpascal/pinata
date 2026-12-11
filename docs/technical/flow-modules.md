# Flow modules of the Zone connection

The rule for every request of the client on the Zone connection that is more than one packet in and one packet out:
map changes, GM commands, NPC menus, ground-item drop, pick-up and destroy, soul stones, merchant trade, buy-back,
inventory moves, the auto-arrange, equipment, item use, item renaming and the account storage are built.

## What a flow is

A flow is one request of the client on the Zone connection, from its packet to its answer: the check of the packet,
the effect on the map instance, the cluster or the database, and the answer packets and log lines. Each flow lives in
one module of the `Zone` part. Fifteen are built; one of them (`Zone.Removal`) is started by the server, not by a packet:

| Flow | Module | Tag | Diagram |
|---|---|---|---|
| map change: gate menu, server menu answer, town portal, `&linkto` | `Zone.Link` | `:map_change` | [`flows/map-change.md`](flows/map-change.md) |
| GM commands: the frame, `&adminlevel`, `&hide`, `&show`, `&dimension`, `&kickout`, `&sethp`, `&setsp`; the item flows `&makeitem`, `&getmoney`, `&cleariv` | `Zone.GmCommand` | `:gm` | [`flows/gm-commands.md`](flows/gm-commands.md) |
| NPC menu and the open NPC: click `0x200A`, answer `0x201D`, end of trade `0x200B`, the shop windows | `Zone.NpcMenu` | `:npc` | [`flows/npc-menu.md`](flows/npc-menu.md) |
| drop and destroy of an item: `0x3007`, the answer `0x3C02` to an item menu | `Zone.Drop` | `:drop` | [`flows/ground-items.md`](flows/ground-items.md) |
| pick-up of a ground item: `0x3009` | `Zone.PickUp` | `:pick_up` | [`flows/ground-items.md`](flows/ground-items.md) |
| soul stones: window `0x3C05`, purchase `0x5001` / `0x5002`, use `0x5007` / `0x5009`, the queue timer | `Zone.SoulStone` | `:soul_stone` | [`flows/soul-stones.md`](flows/soul-stones.md) |
| shop: buy `0x3003`, sell `0x3006` | `Zone.ShopTrade` | `:shop` | [`flows/shop.md`](flows/shop.md) |
| buy-back: `0x3059`, the list packets `0x305B` / `0x305C` / `0x305D` | `Zone.BuyBack` | `:buy_back` | [`flows/buy-back.md`](flows/buy-back.md) |
| rename item: `0xB410` gives the rename right | `Zone.RenameItem` | `:rename_item` | [`flows/character-rename.md`](flows/character-rename.md) |
| item use: `0x3015`, the abort `0x3019`, the potions and their cooldown | `Zone.ItemUse` | `:item_use` | [`flows/item-use.md`](flows/item-use.md) |
| item moves: `0x300B`, `0x300D` (inventory and account storage) | `Zone.ItemMove` | `:item_move` | [`flows/item-move.md`](flows/item-move.md) |
| auto-arrange: `0x304A` | `Zone.Arrange` | `:arrange` | [`flows/auto-arrange.md`](flows/auto-arrange.md) |
| equip, ring equip and unequip: `0x300F`, `0x3010`, `0x3012` | `Zone.Equip` | `:equip` | [`flows/equipment.md`](flows/equipment.md) |
| account storage: the click on a storage keeper, `0x3C08`, deposit `0x301C`, withdraw `0x301E` | `Zone.Storage` | `:storage` | [`flows/storage.md`](flows/storage.md) |
| items the server removes: the per-minute check of the end time, the KQ items after `0x1803` (no packet of the client) | `Zone.Removal` | `:removal` | [`flows/item-removal.md`](flows/item-removal.md) |

## What a flow module holds

The behaviour `Zone.Flow` names three functions; a flow module declares `@behaviour Zone.Flow` and defines them.

- **`packet/2`** (pure): the connection state (`Zone.Handler.t()`) and the decoded packet in, the new state and the
  effects out. It is the check at the trust boundary ([`AGENTS.md`](../../AGENTS.md), "Untrusted input"): the
  answers that depend on the step of the connection, ownership, ranges. It turns every client value into a checked
  value before anything else sees it. Its effects are the effects of `Net.Handler`, among them
  `{:perform, {tag, request}}` with the flow's own tag.
- **`perform/1`** (impure, runs in the connection process): the request in, the flow's result out. Here are the
  calls to `Zone.Presence`, `Cluster.*` and `Persistence`. It returns `{:error, :map_lost}` when it found the map
  instance dead and `{:error, :map_timeout}` when the map instance did not answer in 5 s; a map change also returns
  `{:error, {:removal_timeout, outcome}}` when the removal of the player got no answer and the connection saved the
  leave itself (`Zone.Presence.removal_timeout/0`); every other result is the flow's own.
- **`result/2`** (pure): the connection state and the result in, the new state and the effects out: the answer
  packets, the log lines, a close.
- **The types** `@type request` and `@type result`: the requests `perform/1` takes and the results it returns, used
  in `@spec perform(request()) :: result()` and in the `@spec` of `result/2`, so Dialyzer checks both sides. Tagged
  tuples, no structs.
- **The tables of the flow**: answer packets, refusal codes, log levels and texts (`Zone.Link`: `ack`, `refuse`,
  `level`, `refusal_text`).

## What stays in `Zone.Handler`

- The state struct `Zone.Handler.t()`.
- The dispatch: one `handle_packet/2` clause per packet type and step that names the flow and calls its `packet/2`;
  one `perform/1` clause per flow tag (`{:map_change, request}` → `{:map_change, Zone.Link.perform(request)}`); one
  `handle_info/2` clause per flow tag that calls its `result/2`.
- The one close for `{:error, :map_lost}` of any flow (`Zone: connection closed: map instance lost`, `warning`) and
  the one close for `{:error, :map_timeout}` (`Zone: connection closed: map instance did not answer`, `warning`; the
  connection keeps its presence, so the leave of `terminate/1` saves the player if the map instance answers): the
  flow tag is in the module attribute `@map_call_tags` that both clauses use, and `result/2` of a flow never receives
  either. The same tags answer `{:error, {:removal_timeout, outcome}}`: the line of the leave the connection saved
  itself, the presence dropped, then the same close `map instance did not answer`.
- Map login, map entry, leave, auto-save, sight, movement, chat and actions.

The handler names no request and no result of a flow.

## Rules

- The effects are the list of `Net.Handler` (`{:send, …}`, `{:log, …}`, `{:close, …}`, `{:perform, …}`) and nothing
  else. A flow does not call `Logger`; `Net.Connection` adds the part and the peer address.
- A log line that goes with an answer comes before the send, so a reader of the answer finds the line written.
- A flow changes only the state fields it owns, and its moduledoc names them (`Zone.Link`: `step`, `presence`,
  `menu`, `npc` (cleared on every map change, through `Zone.NpcMenu.closed/1`) and `buy_back` (cleared on every map
  change); `Zone.GmCommand`: none; `Zone.NpcMenu`: `npc`, and `items` only through `closed/1`; `Zone.Drop`: `items`
  and `menu`, which it shares with `Zone.Link` (one server menu per connection: an item menu is
  `{:item, kind, instance, opened_at}`, a gate menu the 3-tuple of `Zone.Link`); `Zone.SoulStone`: `stone_timers` and
  `items` after a successful write (it sets `npc` only through `Zone.NpcMenu.opened/4` and
  `Zone.NpcMenu.result/2`); `Zone.Storage`: `items` (the cells of box 6, `storage_cen`, `cen`; it sets `npc` only
  through `Zone.NpcMenu.opened/4`, `closed/1` and `result/2`); `Zone.ShopTrade`, `Zone.ItemMove` and
  `Zone.RenameItem`: `items`; `Zone.BuyBack`: `buy_back` and `items` after a successful write; `Zone.ItemUse`:
  `items`, `cooldowns`; `Zone.Arrange`: `items`, `arranged_at`; `Zone.PickUp`: `items`; `Zone.Equip`: `items`; `Zone.Removal`: `items`, `expiry_timer?`).
- One flow hands over to another only by returning the other's effect (`&linkto`: `Zone.GmCommand.packet/2` returns
  `Zone.Link.linkto/3`; the click on a Gate NPC: `Zone.NpcMenu.result/2` returns the result of `Zone.Link.click/3`,
  a pure function; the click on a soul stone merchant or a storage keeper: `Zone.NpcMenu.result/2` returns the result of
  `Zone.SoulStone.click/3` or `Zone.Storage.click/3`; a sale: `Zone.ShopTrade.result/2` adds the effects of
  `Zone.BuyBack.sold/3`, and a shop window: `Zone.NpcMenu.result/2` adds those of `Zone.BuyBack.opened/2`, both pure
  functions that change `buy_back`), never by calling its `perform/1`.
- No catch-all clause on the flow's own `result()`: it is a closed set of our own values.
- `packet/2` covers every state the handler's dispatch clause lets through.
- A refactoring of a flow keeps the packets a connection receives and their order; transcripts, masks, deferrals and
  expected packet lists of existing tests are not edited.

## Item flows

The Zone connection owns the item state of its character (ADR 0015): the field `items` of `Zone.Handler.t()`, a
`Zone.Items` with the item instances of inventory (box 9) and equipment (box 8) and the cen, read at every map login
(`Zone.Items.load/3`, [`flows/map-entry.md`](flows/map-entry.md)). While the open NPC is a storage keeper it also
holds the account storage: the instances of box 6 and `storage_cen`, read by `Zone.Storage` at opening
(`Zone.Items.open_storage/2`) and dropped by `Zone.NpcMenu.closed/1` (`Zone.Items.close_storage/1`) wherever the open
NPC is cleared on a connection that stays open ([`flows/storage.md`](flows/storage.md)). The map instance holds only the equipment look. An
item flow follows the rule above with these additions:

- `packet/2` checks the request against the item state (`Zone.Items.fetch/3` of each named cell: an empty cell, an
  unknown item and an unreadable instance are refusals), not against the database.
- `perform/1` calls one `Persistence` function, synchronously, which writes the change and its game log row in one
  transaction.
- `result/2` changes the item state and sends the packets (`Zone.Items.cell_change/3` for `0x3001`,
  `Zone.Items.equip_change/3` for `0x3002`) only on `:ok`. A count of 0 (the stored state differs from the item
  state) or a database failure closes the connection with one `error` line. The one exception is a purchase
  (Z05 §2.4): a database failure answers `0x3004 {0x206}` with one `error` line and the connection stays open; a
  mismatch still closes.

GM commands (`&makeitem`, `&getmoney` and `&cleariv`, `Zone.GmCommand`,
[`flows/gm-commands.md`](flows/gm-commands.md)), inventory moves `0x300B` and `0x300D` (`Zone.ItemMove`,
[`flows/item-move.md`](flows/item-move.md); with box 6 it calls the map instance for the range of the open NPC) and item use (`Zone.ItemUse`, [`flows/item-use.md`](flows/item-use.md)).
The auto-arrange (`Zone.Arrange`, `0x304A`, [`flows/auto-arrange.md`](flows/auto-arrange.md)) reads the live player for
the dead check, simulates the original's steps with `Zone.ItemMove.operation/3` and `change/2` in memory and makes one
`Persistence.arrange_items/3` call for the whole run. Rename items (`Zone.RenameItem`, `0xB410`,
[`flows/character-rename.md`](flows/character-rename.md)) consume one
item and grant the character's rename right. Equip, ring equip and unequip (`Zone.Equip`, [`flows/equipment.md`](flows/equipment.md)) read the live player (level and
class) in `perform/1`, make one `Persistence` call (`change_equipment/3`) and then give the map instance the new
equipment look, which pushes the briefs to the players in sight. Item use reads the live player (map, level, class, HP and SP decide the
checks) and heals on the map instance after the `use_item/1` write (`Zone.Presence.heal/3`). `Zone.Items` holds the
shared item state, cell lookup and builders of `0x1047`, `0x3001` and `0x3002`; `take_one/2` updates the stack after
a successful use or rename-right grant. It constructs GM items with `fresh_gm/2`, finds an inventory cell with
`free_slot/1` (48 cells), and updates state with `put/2`,
`put_stored/2`, `delete/3`, `put_cen/2` and `with_lot/2`. `Zone.ItemMove` also uses `fetch/3`, `first_empty/3` and
`stackable?/1`. Item-move and rename-item flows that do not call the map instance are tested without one, building
state from `Zone.Items.load/3` (`test/zone/item_move_test.exs`, `test/zone/rename_item_test.exs`).
The shop (`Zone.ShopTrade`, [`flows/shop.md`](flows/shop.md)) checks the live player's mode and merchant range
before the item state, so those checks run in `perform/1` through pure decisions on the request's item state. A
purchase database failure answers `0x3004 {0x206}` and keeps the connection open (issue 165, point 7; scenario 21b).
`Zone.Items` provides the shared item state, cell lookup, packet builders and item helpers: `fresh/2` for merchant
attributes, `fresh_gm/2`, `free_slot/1`, `first_empty/1` and `first_empty/3`, `belong/2`, `fetch/3`, `put/2`,
`put_stored/2`, `delete/3`, `take_one/2`, `with_lot/2` and `put_cen/2`. The inventory has 48 cells.
The buy-back flow (`Zone.BuyBack`, [`flows/buy-back.md`](flows/buy-back.md)) keeps the list of sold instances in the
handler and writes a buy-back with `Persistence.buy_back_item/1`; like the shop it checks the live player in
`perform/1`. A buy-back the database cannot write, or whose stored state differs, closes the connection with one
`error` line (the general rule above; only a purchase `0x3003` is the exception).
The soul stone flow (`Zone.SoulStone`) also writes cen and the two soul stone counters in the item state, without
changing an item instance.
The drop and destroy flow (`Zone.Drop`, [`flows/ground-items.md`](flows/ground-items.md)) reads the item state,
deletes or restores instances through `Persistence`, then creates ground items in the map instance. A map refusal
requires a guarded put-back with its own game log row; an unavailable map instance closes the connection without a
put-back. `Zone.Items` supplies the shared item state, `belong/1`, `stored/1` and its `delete/3` operation, alongside
the helpers used by the other item flows.

The pick-up flow (`Zone.PickUp`, [`flows/ground-items.md`](flows/ground-items.md)) calls the map instance twice around
its checks on the item state: first for the ground item with the four checks (`Zone.Presence.ground_item/2`), then,
after the limit and room checks, to take it (`Zone.Presence.pick_up/3`: the same checks and the removal, which decides
a race). One `Persistence` call follows the take; a failed insert closes the connection and the item is not put back.
This flow calls the map instance before `Persistence`; `Zone.Drop` calls `Persistence` first.

## Testing a flow

A flow is tested through its own module, without sockets (`test/zone/link_test.exs`,
`test/zone/gm_command_flow_test.exs`, `test/zone/npc_menu_test.exs`, `test/zone/drop_test.exs`,
`test/zone/pick_up_test.exs`, `test/zone/shop_trade_test.exs`, `test/zone/buy_back_test.exs`,
`test/zone/soul_stone_test.exs`, `test/zone/rename_item_test.exs`, `test/zone/item_use_test.exs`,
`test/zone/item_move_test.exs`, `test/zone/arrange_test.exs`, `test/zone/equip_test.exs`, `test/zone/storage_test.exs`, `test/zone/removal_test.exs`). The test process is
the connection: it enters a character into a map instance of world 200 (`Zone.Presence.enter/3`,
`Zone.Presence.login_complete/1`) and builds the `%Zone.Handler{}` state. Item flows that read only item state need no
map instance; the rename-item and item-move tests build state from `Zone.Items.load/3` alone.
A flow that writes and then calls the map instance tests the failure between the two with `TestMapFailure`
(`test/support/test_map_failure.ex`) in the presence: the map instance answers the reads and fails at the heal
(`test/zone/item_use_test.exs`, `test/zone/soul_stone_test.exs`).
`TestFlow.run/1` (`test/support/test_flow.ex`) takes what `packet/2` returned and carries the effects out as
`Net.Connection` does: a send is collected, a log line is written as `Zone: <message>, peer flow-test`, a close as
`Zone: connection closed: <reason>, peer flow-test` and ends the run, a perform goes through `Zone.Handler.perform/1`
and `Zone.Handler.handle_info/2`. The test asserts the sent packets, the state and, through `TestLog.capture/1`, the
lines (level, part, text). Every refusal gets its packets and its line, every outcome its state. A pure step is also
asserted on its own (`result/2` with a hand-built result).

The socket tests (`test/map_change_test.exs`, `test/gm_command_test.exs`, `test/npc_menu_test.exs`,
`test/drop_test.exs`,
`test/soul_stone_test.exs`, `test/shop_test.exs`, `test/buy_back_test.exs`, `test/rename_right_test.exs`,
`test/item_use_test.exs`, `test/item_move_test.exs`, `test/arrange_test.exs`, `test/equip_test.exs`,
`test/storage_test.exs`, `test/item_removal_test.exs`) and the
replay tests stay for what other connections see and for the bytes on the wire.

## Flows the server starts

`Zone.Removal` has no client packet, so it does not declare `@behaviour Zone.Flow` (the behaviour demands `packet/2`)
and has no `packet/2`. Its pure entries take their place: `login_complete/1` after the result of the login-complete
(`Zone.Handler` calls it with the new state) and `timer/1` on `{:timer, :expiry}`. Both return the new state and a
`{:perform, {:removal, request}}`; `perform/1` and `result/2` are as in every flow, and the rest of the rules holds.

## Adding a flow

1. A module in `Zone` with `@behaviour Zone.Flow`, `@type request`, `@type result`, `packet/2`, `perform/1` and
   `result/2`, and a moduledoc that names its packets, its state fields and its refusals.
2. A tag for the flow (an atom, such as `:map_change`); `packet/2` returns `{:perform, {tag, request}}`.
3. In `Zone.Handler`: the `handle_packet/2` clauses for its packets and steps, one `perform/1` clause and one
   `handle_info/2` clause for the tag.
4. Only for a flow whose `perform/1` calls the map instance (`Zone.RenameItem` does not; `Zone.ItemMove` does only for
   a request that names box 6): the tag in
   `@map_call_tags` of `Zone.Handler`, the tag list of the `{tag, {:error, :map_lost}}`,
   `{tag, {:error, :map_timeout}}` and `{tag, {:error, {:removal_timeout, outcome}}}` clauses of
   `Zone.Handler.handle_info/2`.
5. A test file in `test/zone/` that calls the module directly through `TestFlow.run/1`.
6. The sequence diagram in `docs/technical/flows/` and a line in the table "What a flow is" above.
