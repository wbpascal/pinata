# Flow: account storage

How a player opens the account storage at a storage keeper and moves items and cen between its character and the
storage (issue 200): the click on an NPC of the role `StoreManager` (`0x200A`, `0x201D`), the four pages `0x3C08`, the
deposit `0x301C` / `0x301D` and the withdrawal `0x301E` / `0x301F` of cen, and the item moves `0x300B` / `0x300D` that
name box 6 ([`item-move.md`](item-move.md)). `0x304D` (the client's close) is accepted and does nothing. Modules:
`Zone.Handler`, `Zone.NpcMenu`, `Zone.Storage` (the flow module, tag `:storage`, [`../flow-modules.md`](../flow-modules.md)),
`Zone.ItemMove`, `Zone.Items`, `Persistence`.

The storage is open exactly while the open NPC is a storage keeper (`npc: {:open, %{role: :storage}}`,
[`npc-menu.md`](npc-menu.md)); it has no state of its own besides what the item state holds: the instances of box 6 and
`storage_cen` in `Zone.Items`, read when it opens and dropped by `Zone.NpcMenu.closed/1` wherever the open NPC is
cleared on a connection that stays open (`0x200B`, a range check, a click on another NPC, a map change). Every
operation checks the role and the 1,000 units itself. The per-minute check for expired instances covers box 6 while
the storage is open ([`item-removal.md`](item-removal.md)).

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant P as Persistence (database)
    C->>Z: 0x200A {npc handle}, 0x201D {1}
    Note over Z: Zone.NpcMenu: the NPC row has role StoreManager
    Z->>P: load_account_storage(world, account)
    Note over P: one transaction, writes nothing: the cen (0 without a row) and the instances of box 6
    P-->>Z: {:ok, %{cen, instances}}
    Note over Z: open NPC with role :storage; box 6 and storage_cen into the item state
    Z->>C: 0x3C08 page 0, 1, 2, 3
    C->>Z: 0x300B / 0x300D naming box 6 (inventory and storage)
    Z->>M: the live player (Zone.Presence.current)
    M-->>Z: position
    Note over Z: in range of the open NPC: checks of item-move.md
    Z->>P: move_item / exchange_items / merge_items / move_item_lot / split_item
    Note over P: one transaction: guarded statements, the game log row (item_moved between the boxes)
    P-->>Z: :ok
    Z->>C: 0x3001, 0x3001, 0x300C {0x241} (split: 0x300E {0x441})
    C->>Z: 0x301C {cen} (deposit) or 0x301E {cen} (withdraw)
    Z->>M: the live player
    M-->>Z: position
    Note over Z: amount clamped to the giving side and the room of the receiving side
    Z->>P: move_storage_cen(owner, direction, %{amount, cen, storage_cen})
    Note over P: one transaction: the character's cen and the storage cen, each guarded, the game log row
    P-->>Z: :ok
    Z->>C: 0x1033 {cen}, 0x301D / 0x301F {storage balance, 0xF80}
    C->>Z: 0x200B, 0x304D
    Note over Z: the open NPC and box 6 are dropped; 0x304D does nothing
```

## Opening

`Zone.NpcMenu` hands the click on a `StoreManager` row to `Zone.Storage.click/3`, which asks for one
`Persistence.load_account_storage/2` call (`perform/1`: the one `Persistence` call, one transaction, no write). The
result puts the instances into the cells `{6, slot}` of the item state (`Zone.Items.open_storage/2`), sets
`storage_cen`, makes the NPC the open NPC (`Zone.NpcMenu.opened/4`, role `:storage`) and sends four `0x3C08` in the
page order 0, 1, 2, 3: `u64 cen, u8 0x10, u8 page, u8 open_type 0, u8 count`, the `count` item records of `0x1047`
(`Zone.Items.storage_packets/1`) and one byte 0. A page holds 36 slots (page `p`: slots `p * 36 … p * 36 + 35`); the
slots 72 to 143 are read but cannot be a target. An unknown item or an instance with unreadable attributes keeps its
cell, is not sent, and writes one `warning` line per kind. A failed read sends nothing, clears the open NPC and writes
one `error` line.

## Cen

The amount is clamped: a deposit to `min(requested, cen, max − storage cen)`, a withdrawal to `min(requested, storage
cen, max − cen)` with `max = 9,223,372,036,854,775,807` (`Zone.Storage.decide/4`); 0 is "nothing to move". One
`Persistence.move_storage_cen/3` writes both balances and the game log row (`storage_cen_deposited`,
`storage_cen_withdrawn`) in one transaction; a stored balance that differs from the expected one is `:mismatch` and
closes the connection. Success sends `0x1033 {cen}` first and then the ack with the new storage balance, as captured.

| Code | Meaning | Log (`debug` unless noted) |
|---|---|---|
| `0xF80` | done | – |
| `0xF82` | the storage is not open (balance 0: the connection holds none), or the player is out of range (the open NPC is cleared first, the ack carries the held balance) | `storage deposit refused (0xF82): the account storage is not open` / `… out of range`; withdraw: `storage withdrawal refused …` |
| `0xF83` | nothing to move | `storage deposit refused (0xF83): nothing to move` |
| `0xF88` | database failure; the connection stays open, nothing changed | `error`: `storage deposit failed: character <id>, database failure` (withdraw: `storage withdrawal failed: …`) |
| – | stored cen differs: the connection closes | `error`: `connection closed: storage deposit failed: character <id>, the stored cen differs from the item state` |

`0xF81` (dead) is not built: there is no dead state yet.

## Moves between the boxes

`Zone.ItemMove` accepts box 6 next to box 9 in `0x300B` and `0x300D`. The request is checked first for an open storage
keeper (`0x246` otherwise, before every other check), then in `perform/1` against the live player (the player is on the
map and within 1,000 units of where the NPC opened, else the open NPC is cleared and the answer is `0x246`), then by
the checks of [`item-move.md`](item-move.md). What may enter and leave follows the belong row of the item
(`Zone.ItemMove.may_move?/3`):

| `BelongTypeInfo` row | 9→9 | 9→6 | 6→9 | 6→6 |
|---|---|---|---|---|
| 0 to 3 (`NoStorage` 0, not bound to the account or character) | yes | yes | yes | yes |
| 4, 8 (account-bound: `NoDrop` and `NoTrade`) | yes | yes | yes | yes |
| 5, 6, 7, 9 (character-bound: `NoDrop`, `NoStorage`, `NoTrade`) | yes | no | yes | yes |
| 10 (`NoStorage` only) | yes | no | no | no |

"No" is `0x300C {0x24A}` (a split: then `0x300E {0x442}`). A stack of the same item in the target cell whose item may not
move back (a character-bound item in the inventory) refuses when full (`0x24A`) and, when the sum is over `MaxLot`,
moves whole to the first empty cell of its own box (`0x20A` when none). Sizes: the storage has 72 usable cells (target
slot below 72, else `0x244`; a split `0x445`) and 144 readable ones. Equipment (box 8) never moves straight into the
storage (`0x243`).

A database failure of a move that names box 6 answers `0x300C {0x247}` (a split also `0x300E {0x442}`) with the `error`
line `item move failed: character <id>, database failure` and the connection stays open (nothing changed). A stored
state that differs from the item state closes the connection, as in the inventory.

## Differences from the original and decisions

- **Z04-B8 fixed**: a refused deposit or withdrawal has the full `0x301D` / `0x301F` layout with the current balance;
  the original sent a short packet.
- **Order of the success packets**: `0x1033` first, then `0x301D` / `0x301F`; the issue text lists the reverse, all
  three captures show this order.
- **P02-B17**: the byte behind the items of each `0x3C08` is unwritten in the original; the rebuild sends 0 (the replay
  harness masks it, `{:last, 1}`). The issue text says "without the stray byte"; the later decision of the item replay
  tests keeps the size of the capture.
- **Page order**: 0, 1, 2, 3 (the original sends page 3 first).
- **No check for a second bind item** (decision of issue 166, point 5).
- **The range** is checked per operation and not only on movement.
- `0x247` for a failed move applies to requests that name box 6; moves inside the inventory still close on a database
  failure.
- `0xF81` (dead) is not built.

## Not built

`0x3028` and `0x304C` (dropped by `Net.Connection` with a `debug` line), premium storage sizes, guild storage, the
auto-arrange of the storage (issues 172 and 189).
