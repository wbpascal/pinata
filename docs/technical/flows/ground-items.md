# Flow: drop, destroy, pick-up and ground items

How a player drops an item of the inventory onto the map, how the map instance keeps it as a ground item until it
vanishes, how another player (or the dropper) picks it up, and how an item that may not be dropped is destroyed
(`Zone.Handler`, `Zone.Flow`, `Zone.Drop`, `Zone.PickUp`, `Zone.Items`, `Zone.Presence`, `Zone.MapInstance`,
`Zone.GroundItem`, `Zone.Sight`, `Zone.Placement`, `Persistence`).
Z04 §3.1 and §3.3, Z05 §3, Z09 §5.7 and §11; `capture-validation.md` §19, §30.4, §31.3 to §31.5.

`Zone.Drop` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:drop`), the first item flow:
`Zone.Drop.packet/2` checks `0x3007` against the item state of the connection and the answer `0x3C02` to an item
menu, `Zone.Drop.perform/1` runs the map check, the `Persistence` call and the call to the map instance,
`Zone.Drop.result/2` sends the answers and changes the item state. The connection holds one server menu in its state
field `menu` (shared with the gate menu of `Zone.Link`); an item menu is `{:item, kind, instance, opened_at}`. The
map instance holds the ground items (`Zone.MapInstance`, "Ground items"; the sight rules: [`../sight.md`](../sight.md),
"Ground items"). `Zone.PickUp` is the second flow module of this page (tag `:pick_up`): `packet/2` takes `0x3009`,
`perform/1` asks the map instance twice and calls `Persistence` once, `result/2` sends the answers and puts the item
into the item state.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant D as Database
    participant M as Map instance
    participant O as Other client in sight
    C->>Z: 0x3007 {slot, lot, loc}
    Note over Z: checks 2 to 5 on the item state (table below)
    Z->>M: player(handle)
    M-->>Z: the live player
    alt a refusal (map, box, cell, belong, lot), a worn item, or a menu is open
        Z->>C: 0x3008 {code}
    else droppable
        Z->>C: 0x3C01 "Do you want to discard the item?", 0x3008 {0x301}
        Note over Z: menu = {:item, :drop, instance, position}
    else not droppable but deletable (inventory)
        Z->>C: 0x3C01 "If you discard this item, ...", 0x3008 {0x301}
        Note over Z: menu = {:item, :destroy_first, instance, position}
    end
    alt Cancel (any reply but 0)
        C->>Z: 0x3C02 {1}
        Z->>C: 0x3025 {0x1829}
    else OK of the drop menu
        C->>Z: 0x3C02 {0}
        Note over Z: the cell still holds the instance, else like Cancel
        Z->>M: player(handle)
        M-->>Z: the live player (farther than 1000 units: like Cancel)
        Z->>D: drop_item: delete the row, game log item_dropped
        D-->>Z: :ok
        Z->>M: drop(handle, instance, looting, vanish)
        alt placed
            M->>O: 0x1C0A {handle, item, x, y, dropper, attr 0}
            M-->>Z: the dropper's 0x1C0A {attr 8}
            Z->>C: 0x3001 (cell empty), 0x1C0A {attr 8}, 0x3008 {0x301}
        else pool full, no spot, not on the map
            M-->>Z: the refusal
            Z->>D: return_dropped_item: the row again under its key, game log item_drop_returned
            Z->>C: 0x3008 {0x304 / 0x305}
        end
    else OK of the first destroy menu
        C->>Z: 0x3C02 {0}
        Z->>C: 0x3C01 "Do you want to destory the selected item?"
        C->>Z: 0x3C02 {0}
        Z->>D: destroy_item: delete the row, game log item_destroyed
        D-->>Z: :ok
        Z->>C: 0x3001 (cell empty), 0x3024
    end
    Note over M: every tick, in ascending handle order
    M->>C: right_until reached: 0x1C0A {attr 8} to every viewer
    M->>O: 0x1C0A {attr 8}
    M->>C: vanish_at reached: 0x1805 {handle} to every viewer, the item removed
    M->>O: 0x1805 {handle}
```

## Pick-up

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant D as Database
    participant O as Other client in sight
    C->>Z: 0x3009 {item handle}
    Z->>M: ground_item(handle, item handle)
    Note over M: not on the map, unknown, another dimension or not a ground item, farther than 125 units, no right
    alt a refusal of the map instance
        M-->>Z: the refusal
        Z->>C: 0x300A {0xFFFF, 0, code, handle}
    else the item may be picked up
        M-->>Z: the ground item and the player
        Note over Z: pick-up limit of the item, then room (a stack or an empty cell), on the item state
        alt over the limit or no room
            Z->>C: 0x300A {0xFFFF, 0, 0x34A / 0x346, 0xFFFF}
        else
            Z->>M: pick_up(handle, item handle, key)
            Note over M: the same checks again, then the item is removed
            alt the item is gone (lost race) or a check fails
                M-->>Z: the refusal
                Z->>C: 0x300A {0xFFFF, 0, 0x34B, item handle}
            else taken
                M->>O: 0x3014 {picker, item, lot}, 0x1805 {item handle}
                M-->>Z: the picker's 0x1805
                Z->>D: pick_up_item: the row under its key in the cell, or the lot added to the stack, game log item_picked_up
                alt stored
                    D-->>Z: :ok
                    Z->>C: 0x3001 (the cell), 0x300A {item, lot, 0x341, 0xFFFF}, 0x1805 {item handle}
                else the stored row differs or the database fails
                    D-->>Z: {:error, reason}
                    Note over Z: the connection closes with an error line; the item is not put back
                end
            end
        end
    end
```

## The checks of `0x3009`

In the original's order (Z04 §3.3). A refusal is `0x300A {itemid 0xFFFF, lot 0, code, handle}` with one `debug` line;
the item stays on the ground and the item state, the database and the game log are unchanged. Every code but `0x34B`
carries the handle `0xFFFF`; `0x34B` echoes the requested handle, so that the client removes its stale drop.

| # | Check | Read from | Code |
|---|---|---|---|
| 0 | the player is not on the map (the original's first `0x342` condition; open menu bits, inventory lock and dead mode are not built) | map instance, players | `0x342` |
| 1 | no object with the handle, or the instance key of the take is not the one read | map instance, ground items | `0x34B` |
| 2 | the handle of a player or an NPC, or the item is not shown to the player (`Zone.Sight.sees?/2`: another dimension) | map instance, players, NPCs | `0x343` |
| 3 | farther than 125 units (dist² above 15 625; exactly 125 is allowed), the mover stepped to now | map instance, the player | `0x344` |
| 4 | no pick-up right (`Zone.GroundItem.may_pick_up?/2`) | map instance, the item | `0x345` |
| 5 | the item has a `KQItem` row with a `PickupLimit` above 0 and the inventory (box 9) holds more than the limit with the picked lot (X02-B8 kept: the client shows only "Failed to obtain the item.") | item state, `GameData.KQItem` | `0x34A` |
| 6 | no stack that holds the lot and no empty cell | item state | `0x346` |

Checks 0 to 4 run in the map instance's `ground_item/3`; `pick_up/4` runs them again at the take, so that of two
players who click at once the loser gets `0x34B` from the take: the removal is the atomic step.

**The target.** A stackable item goes onto the first instance of box 9 in slot order with the same item ID, itself a
stack, whose lot plus the picked lot is at most `min(MaxLot, the wire limit of its class)`. Otherwise, and for every
other item, the whole item goes into the first empty cell (slots 0 to 47). Never spread over stacks
(`ShinePlayer_so_ply_PickupItem`). Into a cell the row is created again under its kept item key; onto a stack the lot
is added and the picked key ends (`Persistence.pick_up_item/4`, game log `item_picked_up`).

**Packets.** The picker gets `0x3001` (the cell: the new item, or the grown stack), `0x300A {item, lot, 0x341, 0xFFFF}`
and `0x1805 {item handle}`, in this order. Every other viewer of the item (`Zone.Sight.viewers/2`) gets `0x3014
{picker name, item, lot}` and `0x1805 {item handle}` in one delivery at the take, before the insert, as the original
sends `0x3014` before its database answer.

**A failed insert** (`:mismatch`, `:database`) closes the connection with one `error` line; the ground item stays
removed and nothing is sent to the picker. A map instance that is dead or does not answer at either call is answered
by the handler (`map instance lost`, `map instance did not answer`); a take that timed out may still run later and
remove the item.

## The checks of `0x3007`

In the original's order (Z04 §3.1). The map check runs in `perform/1` before the others take effect, so on a map
without `CanItem` even an empty cell answers `0x30E`.

| # | Check | Answer |
|---|---|---|
| 1 | no `FieldList` row of the player's map, or `CanItem` 0 | `0x3008 {0x30E}` |
| 2 | box 3, 13, 14 or 16 (mini-house boxes; only on a KQ map, none runs) | `0x3008 {0x30E}` |
| 2 | any other box but 8 (equipment) and 9 (inventory) | `0x3008 {0x303}` |
| 3 | the cell is empty, or holds an unknown or unreadable instance | `0x3008 {0x303}` |
| 4 | not droppable (`BelongTypeInfo.NoDrop` of the effective row, `Zone.Items.belong/1`) and in box 8, or not deletable, or a dangling `bt_inx` | `0x3008 {0x30D}` |
| 4 | not droppable but deletable, in the inventory, a server menu open | `0x3008 {0x13C1}` |
| 4 | not droppable but deletable, in the inventory | the first destroy menu, `0x3008 {0x301}` |
| – | droppable and worn (box 8) | `0x3008 {0x302}`, `debug` line (not built: the equipment flow, [`equipment.md`](equipment.md), exists, a drop of a worn item stays refused) |
| 5 | droppable and the cell's lot above the request's (whole stacks only) | `0x3008 {0x303}` |
| 6 | droppable, a server menu open | `0x3008 {0x13C1}` |
| 6 | droppable | the drop menu, `0x3008 {0x301}` |

A player no longer on the map gets `0x3008 {0x302}`. The request's `loc` is never read.

**The belong rule.** `ItemInfo.bt_inx` names a `BelongTypeInfo` row. A row with `PutOnBelonged` 1 restricts only a
bound instance (attribute `bound`); an unbound one uses row 0. Droppable is `NoDrop` 0, deletable `NoDelete` 0.

**The spot.** `Zone.Placement.place/4` around the dropper's position with spacing 25 (the spiral of `fm_Marking`, 31
rings): the dropper's own point first, then one random point of each ring first. A point is taken when its cell is
free and no ground item of any dimension lies within 25 units (`so_collesioncheck`, `dist² < 25²`); players and NPCs
do not count. No point in 31 rings: `0x305`.

**The pool.** Handles 10500 to 13499 per map instance, counting on from the last one given and wrapping; a handle in
use is skipped. 3000 ground items fill the map: `0x304`.

**Times.** `ItemInfoServer.looting` (the pick-up right of the dropper alone) and `ItemInfoServer.Vanish`, both in
milliseconds from the drop, checked on the map instance's tick (`Clock`). The tick runs only while the map has
players. Ground items stay when their dropper leaves, die with the map instance and are not handed over; the vanish
writes nothing.

## Log lines

| Level | Line | When |
|---|---|---|
| `debug` | `Zone: item drop refused: character <id>: a worn item cannot be dropped yet` | `0x3007` for a droppable worn item |
| `debug` | `Zone: item menu answer dropped: the cell changed` | an OK whose cell no longer holds the instance of the menu |
| `debug` | `Zone: item menu answer dropped: too far from where the menu opened` | an OK farther than 1000 units |
| `debug` | `Zone: item menu answer dropped: not on the map` | an OK from a player no longer on the map |
| `debug` | `Zone: item drop refused: character <id>, map <map>: no free spot` | the map instance found no spot; the row is back |
| `debug` | `Zone: item drop refused: character <id>: not on the map` | the map instance no longer had the player; the row is back |
| `warning` | `Zone: item drop refused: character <id>, map <map>: no free ground item handle` | 3000 ground items on the map; the row is back |
| `error` | `Zone: connection closed: item drop failed: character <id>, item key <key>: the stored item differs` | the stored row differs from the item state |
| `error` | `Zone: connection closed: item drop failed: character <id>, item key <key>: database failure` | the database failed |
| `error` | `Zone: connection closed: item drop failed: character <id>, item key <key>: not put back: <reason>` | the put-back failed: the item is lost, its `item_dropped` row names it |
| `debug` | `Zone: item pick-up refused (0x<code>): character <id>: <reason>` | `0x3009` refused: `not on the map` (`0x342`), `no such ground item` (`0x34B`), `another dimension or not a ground item` (`0x343`), `farther than 125 units` (`0x344`), `no pick-up right` (`0x345`), `over the pick-up limit of the item` (`0x34A`), `inventory full` (`0x346`) |
| `error` | `Zone: connection closed: item pick-up failed: character <id>, item key <key>: the stored item differs` / `… database failure` | the insert of a picked-up item failed; the item is lost, its `item_dropped` row names it |
| `error` | `Zone: connection closed: item destroy failed: character <id>, item key <key>: <reason>` | the destroy found the row different or the database failed |

A successful drop, destroy or pick-up writes no server log line: the game log has the row. A map instance found dead
after the delete closes the connection with `map instance lost`, one that does not answer with `map instance did not
answer` (`Zone.Handler`); there is no put-back then: a dead instance lost the item with its `item_dropped` row, a
slow one still creates the ground item.

## Differences from the original

- **Z04-B3 fixed:** every refusal of this flow is a `0x3008` of the handler.
- **Z18-B16 fixed:** the pick-up bit of `0x1C0A` and `0x1C0B` is computed for each receiver.
- **P02-B27 fixed for ground items:** a GM who changes dimension no longer sees the ground items of the dimension it
  left ([`../sight.md`](../sight.md), "Dimension change").
- **C01-B12 kept:** a Cancel answers `0x3025 {0x1829}`.
- **No cell lock:** between the menu and the OK the cell is not locked; the OK runs only when the cell still holds
  exactly the instance of the menu.
- **X02-B8 kept:** the pick-up limit of a kingdom quest item counts the inventory only and is answered `0x34A`, which
  the client shows as "Failed to obtain the item."
- **`0x3014` goes to the viewers of the item**, not to the picker's party or everyone on the map.
- **Not built:** dropping a worn item with its unequip (the equipment flow, [`equipment.md`](equipment.md), exists; the
  drop of a worn item is not built), `ii_DropLot` (a part of a stack), cen on the
  ground, mob drops, the party, raid, dice and quest-only pick-up rules, the second-bind-item refusal `0x20D`, `0x34C`,
  the `MoveSpdRate` and `AbsoluteAttack` columns of `KQItem.shn`, the other `0x342` conditions of the pick-up (open
  menu bits, inventory lock, dead mode), the chest-content and minimon branches of destroy, `0x3C0F`, the
  `0x1035` after a drop (milestone 4), the checks on state Pinata does not have (dead or riding mode, inventory lock,
  casting, KQ map).
