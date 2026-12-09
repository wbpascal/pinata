# Flow: item moves

How the client moves, exchanges, stacks and splits the items of its inventory (box 9): `0x300B NC_ITEM_RELOC_REQ
{from, to}` and `0x300D NC_ITEM_SPLIT_REQ {from, to, lot}` (`Zone.Handler`, `Zone.Flow`, `Zone.ItemMove`,
`Zone.Items`, `Persistence`, `Persistence.ItemOperation`). A location is `box <<< 10 ||| slot`.

`Zone.ItemMove` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:item_move`) and owns the state
field `items` (`Zone.Items`, read at the map login, [`map-entry.md`](map-entry.md)). `Zone.ItemMove.packet/2` checks
the request against the item state and chooses the operation, `Zone.ItemMove.perform/1` makes the one `Persistence`
call of the operation (one transaction with its game log row), `Zone.ItemMove.result/2` replaces the item state and
sends the packets. The map instance takes no part: the tag is not in `@map_call_tags` of `Zone.Handler`.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant P as Persistence (database)
    C->>Z: 0x300B {from, to}
    Note over Z: check against the item state (Zone.ItemMove.operation/3)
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
    end
```

## Operations

`0x300B` becomes one of four operations, chosen in this order (issue 161, point 1; `Zone.ItemMove.operation/3` and
`choose/5`). `MaxLot` is the smaller of `ItemInfo.MaxLot` and the largest lot the wire field of the item's class
holds; with the 2016 data it is `ItemInfo.MaxLot`. "Back" means the target item may move to the source cell.

| Cells | Operation | `Persistence` | Game log |
|---|---|---|---|
| the target is empty | move | `move_item/3` | none |
| another item, or not a stack | exchange | `exchange_items/3` | none |
| the same stack, the sum fits `MaxLot` | merge | `merge_items/4` | `item_merged` |
| the same stack, the target at or over `MaxLot`, back | exchange | `exchange_items/3` | none |
| the same stack, the target at or over `MaxLot`, not back | refused `0x24A` | – | – |
| the same stack, the sum over `MaxLot`, back | split-and-merge of `MaxLot` − target lot | `move_item_lot/5` | `item_lot_moved` |
| the same stack, the sum over `MaxLot`, not back | move of the whole source to the first empty cell (`0x20A` when none) | `move_item/3` | none |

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
| box 6 (account storage) | `0x246` | `0x246` | `the account storage is not open` |
| another box than 9 | `0x243` | `0x44C` | `not a box of a move` |
| source slot ≥ 192 or target slot ≥ 48 | `0x244` | `0x445` | `slot out of range` |
| an item that may not move; an unknown or unreadable occupant | `0x24A` | `0x300C {0x24A}`, then `0x300E {0x442}` | `the item may not move` |
| move: an exchange of two items from source slot ≥ 48 | `0x244` | – | `slot out of range` |
| empty source (split: also an unknown or unreadable source) | `0x245` | `0x448` | `no item in the source slot` |
| split: the target is occupied | – | `0x446` | `the target slot is occupied` |
| split: not a stack, lot 0, lot ≥ the stack | – | `0x442` | `lot <n> of <stack>` |
| move: no empty cell for the fallback | `0x20A` | – | `no empty slot` |

A `0x300B` or `0x300D` of the wrong size is dropped by `Net.Connection` like any packet of the wrong size (one
`debug` line, the connection stays open; [`../processes.md`](../processes.md)).

## Sizes and rules

- The inventory has 48 usable cells (a target slot is below 48: `ItemInventory::ib_BagSizeInput` @ FUN_00643030,
  `(6 + 3 · MoreInven) · 8`) and 192 readable ones (a source slot is below 192: `ib_BagSizeOutput` @ FUN_00643060).
- Inside the inventory an item may move when its `BT_Inx` row exists (`CItemAuthorityBase::IA_CanInvenReloc`
  @ FUN_00632280). A dangling `BT_Inx` (possible with `data.strict_references = false`) refuses; for the split the
  answer is `0x300C {0x24A}` and then `0x300E {0x442}` (Z04-B3 fixed: the original sent only the `0x300C`). As every
  instance of one item has the same belong row, the rows "not back" of the operation table are reached by no client
  yet; they are tested through `choose/5`.

## Not built

- The account storage (box 6): every request that names it answers `0x246` until issue 200 opens it, with the
  box-to-box belong matrices and the game log row `item_moved`. The 2016 binary answers a split with a closed storage
  with `0x443` (zone 0x539bde); `0x246` follows issue 161.
- Extra-inventory pages (`MoreInven`), the dead state (`0x242` / `0x442` answer only the step `:loading` now), the
  original's cell locks and its "split pending" state.

## Codes read from the 2016 zone binary

`sp_ItemReloc` @ FUN_00536780 and `sp_NC_ITEM_SPLIT_REQ` @ FUN_00539a40 give the codes the issue does not list:
`0x300B` with an empty source answers `0x245`; an exchange of two different items from source slot 48 or more
`0x244`; `0x300D` with `from == to` `0x445` (push at zone 0x539b8d; Z04 §4.2 says `0x442` / `0x443`, which is wrong);
`0x300D` with an empty source `0x448`.
