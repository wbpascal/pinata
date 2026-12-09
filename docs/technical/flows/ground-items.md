# Flow: drop, destroy and ground items

How a player drops an item of the inventory onto the map, how the map instance keeps it as a ground item until it
vanishes, and how an item that may not be dropped is destroyed (`Zone.Handler`, `Zone.Flow`, `Zone.Drop`,
`Zone.Items`, `Zone.Presence`, `Zone.MapInstance`, `Zone.GroundItem`, `Zone.Sight`, `Zone.Placement`, `Persistence`).
Z04 §3.1, Z05 §3, Z09 §5.7 and §11; `capture-validation.md` §19, §30.4, §31.3 to §31.5.

`Zone.Drop` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:drop`), the first item flow:
`Zone.Drop.packet/2` checks `0x3007` against the item state of the connection and the answer `0x3C02` to an item
menu, `Zone.Drop.perform/1` runs the map check, the `Persistence` call and the call to the map instance,
`Zone.Drop.result/2` sends the answers and changes the item state. The connection holds one server menu in its state
field `menu` (shared with the gate menu of `Zone.Link`); an item menu is `{:item, kind, instance, opened_at}`. The
map instance holds the ground items (`Zone.MapInstance`, "Ground items"; the sight rules: [`../sight.md`](../sight.md),
"Ground items").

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
| `error` | `Zone: connection closed: item destroy failed: character <id>, item key <key>: <reason>` | the destroy found the row different or the database failed |

A successful drop or destroy writes no server log line: the game log has the row. A map instance found dead after
the delete closes the connection with `map instance lost`, one that does not answer with `map instance did not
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
- **Not built:** pick-up `0x3009` (issue 192, which adds it to this file), dropping a worn item with its unequip
  (the equipment flow, [`equipment.md`](equipment.md), exists; the drop of a worn item is not built), `ii_DropLot` (a part of a stack), cen on the ground, mob drops, the party, raid, dice and quest-only
  pick-up rules, the second-bind-item refusal, the chest-content and minimon branches of destroy, `0x3C0F`, the
  `0x1035` after a drop (milestone 4), the checks on state Pinata does not have (dead or riding mode, inventory lock,
  casting, KQ map).
