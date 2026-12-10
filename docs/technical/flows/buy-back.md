# Flow: buy-back

How an item sold to a merchant enters the buy-back list of the connection, how the client learns of the list (`0x305B`,
`0x305C`, `0x305D`) and how the player buys an entry back (`0x3059`, answered with `0x305A`) (`Zone.Handler`,
`Zone.BuyBack`, `Zone.ShopTrade`, `Zone.NpcMenu`, `Zone.Link`, `Zone.Items`, `Zone.Presence`, `Zone.MapInstance`,
`Persistence.buy_back_item/1`). The merchant is the open NPC of the connection ([`npc-menu.md`](npc-menu.md)); the sale
that fills the list is in [`shop.md`](shop.md).

`Zone.BuyBack` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:buy_back`). It owns the state
field `buy_back` of `Zone.Handler` and changes the item state `items` after a successful write; it reads `npc`.
`Zone.ShopTrade.result/2` hands each sold instance to `Zone.BuyBack.sold/3` and `Zone.NpcMenu.result/2` asks
`Zone.BuyBack.opened/2` for the list packet of a shop that opens; both are pure functions that return effects.
`Zone.BuyBack.perform/1` reads the live player from the map instance, decides with the pure `Zone.BuyBack.decide/1`
and writes the change in one transaction, as the shop does.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant D as Database
    Note over Z: a sale (shop.md) succeeded: Zone.BuyBack.sold/3 adds the entry
    alt the open NPC is an Item or Weapon merchant
        Z->>C: 0x305D {handle} of the entry pushed out (the 43rd sale only)
        Z->>C: 0x305C {handle, item, attribute}
    end
    C->>Z: 0x2200 NPC click, 0x201D {1}
    Z->>C: the shop window 0x3C09 / 0x3C0B
    opt Item or Weapon merchant and the list is not empty
        Z->>C: 0x305B {count, entries}
    end
    C->>Z: 0x3059 {handle}
    Z->>M: player(handle)
    M-->>Z: the live player
    Note over Z: decide: mode, open NPC, its role, range, entry, item row, level, cen, target cell
    alt a check fails
        Z->>C: 0x305A {code}
    else every check passes
        Z->>D: buy_back_item: one transaction (cen with expected balance, instance, game log row)
        alt written
            D-->>Z: the key of the instance
            Z->>C: 0x1033 {cen}
            Z->>C: 0x3001 {cell, item}
            Z->>C: 0x305D {handle}
            Z->>C: 0x305A {0x3668}
        else the database failed or the stored state differs
            D-->>Z: database / mismatch
            Note over Z: error line, connection closed
        end
    end
```

## The list

- At most 42 entries, oldest first. An entry holds the sold instance with the lot sold and the key it was sold from.
  A stack sold in two parts gives two entries. The 43rd entry pushes the oldest out.
- The handle is a counter of the connection that starts at 0 and runs to `0xFFFE`, then starts at 0 again (`0xFFFF` is
  the original's "no handle"). It is not stored; a handle is unique among the entries of the list in practice (42
  entries cannot span a wrap of 65,535).
- `0x305C {handle, item ID, attribute}` after a sale and `0x305D {handle}` for an entry that leaves go to the client
  only while the open NPC is an `Item` or `Weapon` merchant (P02-B32 kept: a sale at a `Skill` or `WeaponTitle` merchant
  enters the list and pushes the oldest out without a packet, so the client's list and the server's differ until the
  shop of an `Item` or `Weapon` merchant opens). `0x305C` is always 105 payload bytes: the attribute and zeros up to
  101 bytes (P02-B16 fixed; the original sends the stale bytes of its send buffer behind the attribute).
- `0x305B {count, entries}` follows the shop window of an `Item` or `Weapon` merchant, one element per entry in list
  order: `<<4 + attribute size, handle::little-16, item ID::little-16, attribute>>`. An empty list sends nothing.
  `0x305B` is read in the reconstruction (Z31 §4.2), not captured. What the client shows of an older list after a map
  change was not checked.
- The list ends at every map change (`Zone.Link` starts a new one and the counter starts at 0), at the logout and with
  the connection. It is never stored.

## Buy-back

The first failing check answers `0x305A` with its code, after one `debug` line `buy-back refused (0x<code>): <reason>`;
the connection stays open and the entry stays in the list.

| # | Check | Code | Client |
|---|---|---|---|
| 1 | the player's stance is not 1 or 2 | `0x3669` | nothing |
| 2 | no NPC is open (an NPC menu that is only asked counts as none) | `0x3669` | nothing |
| 3 | the open NPC is not an `Item` or `Weapon` merchant | `0x3671` | nothing |
| 4 | the player is farther than 1000 units from where the merchant opened | `0x3669` | nothing |
| 5 | the list has no entry with the handle | `0x366A` | nothing |
| 6 | the entry's item has no game data row | `0x366A` | nothing |
| 7 | the level is below `BuyDemandLv` | `0x366B` | "Please check item purchase level." (Z04-B2 fixed) |
| 8 | `SellPrice` × lot is above the cen | `0x366C` | "Not enough money to buy the item." |
| 9 | no stack with room and no empty cell | `0x366D` | "Inventory is full." |

The original answers `0x3671` when no NPC is open, because its role check runs first; the rebuild answers `0x3669`.
Z04-B2: the original answered the level refusal with the purchase answer `0x3004 {0x366B}`, which the client ignores.

The price is `SellPrice` × the lot of the entry (the game data row, not a stored price). A stackable entry is added to
the first inventory stack (slot order) of the same item with `stack lot + entry lot ≤ MaxLot`; else, and for every
other entry, it goes into the first empty cell of the 48-cell inventory (`Zone.Items.first_empty/1`), not the cell it
was sold from (capture-validation §26.3). A success sends `0x1033 {cen}`, `0x3001` of the cell (the grown stack or the
new instance), `0x305D {handle}` and `0x305A {0x3668}`, in the captured order (§26.3, §29.5), and the entry leaves the
list.

## The key

- An entry of a **whole** sale (the row was deleted) returns into an empty cell **under its old key**: the item
  instance has the key it had before the sale. No client packet shows the key; the tests read the database.
- An entry of a **part** sale returns into an empty cell under a **new** key: the old key still belongs to the rest of
  the stack, and a second row under it would be refused. (A client can reach the case: sell 1 of a stack, fill the
  stack again by a purchase, buy the 1 back.)
- Merged into a stack, the entry's key ends; the stack keeps its own.
- The game log row names the key of the created or grown instance (`item_key`) and the key the item was sold from
  (`details.sold_key`).

## Failed write

A buy-back the database cannot write, or whose stored cen or cell differs from the item state, closes the connection
with one `error` line `buy-back failed: character <id>, item <item>, database failure` or `…, the item state differs
from the database` (the general rule of [`../flow-modules.md`](../flow-modules.md), "Item flows"). Nothing is written.

## Differences from the original

- The list ends at every map change; the original carried it to the next map.
- An item bought back into an empty cell keeps its key (a part of a stack gets a new one); the original always created
  a new key.
- Z04-B2 fixed: the level refusal is `0x305A {0x366B}`, not `0x3004 {0x366B}`.
- P02-B16 fixed: `0x305C` ends with zeros, not with stale bytes. P02-B32 kept. P02-B31 is fixed in the NPC click
  ([`npc-menu.md`](npc-menu.md)).
- No open NPC answers `0x3669`, not `0x3671`.

## Game log

A buy-back writes one row `item_bought_back` in the same transaction ([`../persistence.md`](../persistence.md), "Game
log"): the character, the map, the item key and ID, the lot (`count`), the cen change (negative) and the cen after it,
and `details` with box, slot, `lot_after`, the merchant's mob name and `sold_key`.
