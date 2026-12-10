# Flow: item moves

How the client moves, exchanges, stacks and splits the items of its inventory (box 9) and, while a storage keeper is
open, of the account storage (box 6, [`storage.md`](storage.md)): `0x300B NC_ITEM_RELOC_REQ
{from, to}` and `0x300D NC_ITEM_SPLIT_REQ {from, to, lot}` (`Zone.Handler`, `Zone.Flow`, `Zone.ItemMove`,
`Zone.Items`, `Persistence`, `Persistence.ItemOperation`). A location is `box <<< 10 ||| slot`.

`Zone.ItemMove` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:item_move`) and owns the state
field `items` (`Zone.Items`, read at the map login, [`map-entry.md`](map-entry.md)). `Zone.ItemMove.packet/2` checks
the request against the item state and chooses the operation, `Zone.ItemMove.perform/1` makes the one `Persistence`
call of the operation (one transaction with its game log row), `Zone.ItemMove.result/2` replaces the item state and
sends the packets. A request that names box 6 also calls the map instance (`Zone.Presence.current/1`, to check that
the player still stands within 1,000 units of the open NPC); a request inside the inventory does not. The tag is in
`@map_call_tags` of `Zone.Handler` for that call.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant P as Persistence (database)
    C->>Z: 0x300B {from, to}
    Note over Z: check against the item state (Zone.ItemMove.operation/3)
    opt the request names box 6
        Note over Z: no storage keeper open: 0x300C {0x246}
        Z->>M: Zone.Presence.current (the player's position)
        M-->>Z: the player
        Note over Z: out of range: the open NPC is cleared, 0x300C {0x246}
    end
    alt refused
        Z->>C: 0x300C {code}
        Note over Z: one debug line, nothing written
    else from == to
        Z->>C: 0x300C {0x241}
    else move, exchange, merge or split-and-merge
        Z->>P: move_item / exchange_items / merge_items / move_item_lot
        Note over P: one transaction: guarded statements, the game log row
        P-->>Z: :ok
        Z->>C: 0x3001 {source cell}
        Z->>C: 0x3001 {target cell}
        Z->>C: 0x300C {0x241}
    end
    C->>Z: 0x300D {from, to, lot}
    alt refused
        Z->>C: 0x300E {code} (an item that may not move: 0x300C {0x24A}, then 0x300E {0x442})
        Note over Z: one debug line, nothing written
    else split
        Z->>P: split_item
        Note over P: one transaction: the source's lot, the new instance, item_split
        P-->>Z: {:ok, new key}
        Z->>C: 0x3001 {source cell}
        Z->>C: 0x3001 {new cell}
        Z->>C: 0x300E {0x441}
    end
    alt the transaction fails (the stored items differ, or a database failure)
        P-->>Z: {:error, :mismatch | :database}
        Note over Z: close, one error line "item move failed: character <id>, …"; nothing sent
        Note over Z: a database failure of a request that names box 6: 0x300C {0x247} (a split: then 0x300E {0x442}), the same error line, the connection stays open
    end
```

## Operations

`0x300B` becomes one of four operations, chosen in this order (issue 161, point 1; `Zone.ItemMove.operation/3` and
`choose/5`). `MaxLot` is the smaller of `ItemInfo.MaxLot` and the largest lot the wire field of the item's class
holds; with the 2016 data it is `ItemInfo.MaxLot`. "Back" means the target item may move to the source cell.

| Cells | Operation | `Persistence` | Game log |
|---|---|---|---|
| the target is empty | move | `move_item/3` | `item_moved` between the boxes, else none |
| another item, or not a stack | exchange | `exchange_items/3` | two `item_moved` between the boxes, else none |
| the same stack, the sum fits `MaxLot` | merge | `merge_items/4` | `item_merged` |
| the same stack, the target at or over `MaxLot`, back | exchange | `exchange_items/3` | none |
| the same stack, the target at or over `MaxLot`, not back | refused `0x24A` | – | – |
| the same stack, the sum over `MaxLot`, back | split-and-merge of `MaxLot` − target lot | `move_item_lot/5` | `item_lot_moved` |
| the same stack, the sum over `MaxLot`, not back | move of the whole source to the first empty cell of the target's box (`0x20A` when none) | `move_item/3` | `item_moved` between the boxes, else none |

`0x300D` splits `lot` off a stack into an empty cell (`split_item/5`, `item_split`). The new instance has upgrade 0,
no end time and no stored attributes. The two `0x3001` are the source cell (for a split it names itself as the other
cell) and the target cell. Stacks over `MaxLot` are never clamped or repaired: they load and send as they are
(scenario 21d, capture-validation §21.3), 60 onto 60 and 20 onto 60 are exchanges.

The exchange is three guarded statements under the unique index of the cell: the instance with the lower item key
moves to slot −1 of its own box, the other moves to its cell, then the first moves from slot −1 to the cell of the
other. Each statement is checked for its affected-row count; a count other than 1 rolls everything back.

## Refusals

Checked in this order; each writes one `debug` line (`item move refused: character <id>, <text>` or
`item split refused: …`) before the answer, and the connection stays open.

| Reason | `0x300B` | `0x300D` | Text |
|---|---|---|---|
| step `:loading` (before `0x1803`) | `0x242` | `0x442` | `not in the world` |
| split: `from == to` | – | `0x445` | `source and target are the same slot` |
| box 6 (account storage) while no storage keeper is open or the player is out of range | `0x246` | `0x246` | `the account storage is not open` |
| another box than 6 and 9 | `0x243` | `0x44C` | `not a box of a move` |
| source slot ≥ the readable size (192; box 6: 144) or target slot ≥ the usable size (48; box 6: 72) | `0x244` | `0x445` | `slot out of range` |
| an item that may not move; an unknown or unreadable occupant | `0x24A` | `0x300C {0x24A}`, then `0x300E {0x442}` | `the item may not move` |
| move: an exchange of two items from a source slot ≥ the usable size of its box | `0x244` | – | `slot out of range` |
| empty source (split: also an unknown or unreadable source) | `0x245` | `0x448` | `no item in the source slot` |
| split: the target is occupied | – | `0x446` | `the target slot is occupied` |
| split: not a stack, lot 0, lot ≥ the stack | – | `0x442` | `lot <n> of <stack>` |
| move: no empty cell for the fallback | `0x20A` | – | `no empty slot` |
| a database failure of a request that names box 6 | `0x247` | `0x300C {0x247}`, then `0x300E {0x442}` | `error` line `item move failed: character <id>, database failure` |

A `0x300B` or `0x300D` of the wrong size is dropped by `Net.Connection` like any packet of the wrong size (one
`debug` line, the connection stays open; [`../processes.md`](../processes.md)).

## Sizes and rules

- The inventory has 48 usable cells (a target slot is below 48: `ItemInventory::ib_BagSizeInput` @ FUN_00643030,
  `(6 + 3 · MoreInven) · 8`) and 192 readable ones (a source slot is below 192: `ib_BagSizeOutput` @ FUN_00643060).
- The account storage has 72 usable cells (a target slot is below 72, `0x244`; a split `0x445`) and four pages of 36
  that the client reads (a source slot is below 144).
- An item may move when its `BT_Inx` row exists and `Zone.ItemMove.may_move?/3` allows the move between the boxes
  (`CItemAuthorityBase::IA_CanInvenReloc` @ FUN_00632280, `IA_CanStorage` @ FUN_00632110). The row is the effective
  one of `Zone.Items.belong/1` (an unbound bind-on-equip item uses row 0). Character-bound (`NoDrop`, `NoStorage` and
  `NoTrade` all 1): 9→9, 6→9 and 6→6, not 9→6. Account-bound (`NoDrop` and `NoTrade` 1): every direction. Any other
  row: every direction when `NoStorage` is 0, else only 9→9. Equipment (box 8) never moves straight into the storage
  (`0x243`). A dangling `BT_Inx` (possible with `data.strict_references = false`) refuses; for the split the answer is
  `0x300C {0x24A}` and then `0x300E {0x442}` (Z04-B3 fixed: the original sent only the `0x300C`).
- The two "not back" rows of the operation table are reached by a character-bound stack in the storage that is
  dropped onto a stack of the same item in the inventory (capture 53, scenarios s9 to s11): the target may not move
  back into the storage. A target stack at or over `MaxLot` answers `0x24A`; a stack with room moves whole to the first
  empty inventory cell (`0x20A` when there is none).
- The persisted instance of box 6 has no character (`character_id` null, `item_instances` check), its world and
  account are the connection's; `Persistence` takes both from the item owner and the box.

## Not built

- The 2016 binary answers a split with a closed storage with `0x443` (zone 0x539bde); `0x246` follows issue 161 and
  the capture of the closed move.
- The end time of the stored items (issue 194) and the premium sizes of the storage.
- Extra-inventory pages (`MoreInven`), the dead state (`0x242` / `0x442` answer only the step `:loading` now), the
  original's cell locks and its "split pending" state.

## Codes read from the 2016 zone binary

`sp_ItemReloc` @ FUN_00536780 and `sp_NC_ITEM_SPLIT_REQ` @ FUN_00539a40 give the codes the issue does not list:
`0x300B` with an empty source answers `0x245`; an exchange of two different items from source slot 48 or more
`0x244`; `0x300D` with `from == to` `0x445` (push at zone 0x539b8d; Z04 §4.2 says `0x442` / `0x443`, which is wrong);
`0x300D` with an empty source `0x448`.
