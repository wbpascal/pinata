# Flow: buying and selling at a merchant

How a player buys a good of the open merchant's shop list for cen (`0x3003`) and sells an inventory item for cen
(`0x3006`) (`Zone.Handler`, `Zone.ShopTrade`, `Zone.Shop`, `Zone.Items`, `Zone.NpcMenu.open_in_range/2`,
`Zone.Presence`, `Zone.MapInstance`, `Persistence.buy_item/1`, `Persistence.sell_item/1`). The merchant is the open
NPC of the connection ([`npc-menu.md`](npc-menu.md)); the cen and the item instances are the item state of the
connection (`Zone.Items`, ADR 0015).

`Zone.ShopTrade` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:shop`) and the first item
flow. `Zone.ShopTrade.packet/2` builds the request in step `:in_world` with the open NPC and the item state;
`Zone.ShopTrade.perform/1` reads the live player from the map instance, decides with the pure functions
`Zone.ShopTrade.decide_buy/1` and `Zone.ShopTrade.decide_sell/1` and writes the change in one transaction;
`Zone.ShopTrade.result/2` replaces the item state and sends the answer. The checks run in `perform/1` because the
original checks the mode and the range of the merchant, which need the live player, before and between the checks
of the item state.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant D as Database
    C->>Z: 0x3003 {item id, lot}
    Z->>M: player(handle)
    M-->>Z: the live player
    Note over Z: decide_buy: mode, open merchant in range, item, level, shop list, price, lot, cen, bind item, class, cell
    alt a check fails
        Z->>C: 0x3004 {code}
    else every check passes
        Z->>D: buy_item: one transaction (cen with expected balance, instance, game log row)
        alt written
            D-->>Z: the key of the instance
            Z->>C: 0x1033 {cen}
            Z->>C: 0x3001 {cell, item}
            Z->>C: 0x3004 {0x201}
        else the database failed
            D-->>Z: database
            Z->>C: 0x3004 {0x206}
            Note over Z: error line, the connection stays
        else the stored state differs
            D-->>Z: mismatch
            Note over Z: error line, connection closed
        end
    end
    C->>Z: 0x3006 {slot, lot}
    Z->>M: player(handle)
    M-->>Z: the live player
    Note over Z: decide_sell: mode, open merchant, slot, cell, belong row, MaxLot, range, price, lot
    alt a check fails
        Z->>C: 0x3005 {code}
    else every check passes
        Z->>D: sell_item: one transaction (cen with expected balance, instance, game log row)
        alt written
            D-->>Z: ok
            Z->>C: 0x1033 {cen}
            Z->>C: 0x3001 {cell, item or empty}
            opt Item or Weapon merchant
                Z->>C: 0x305C {buy-back entry}
            end
            Z->>C: 0x3005 {0x381}
        else the database failed or the stored state differs
            D-->>Z: database / mismatch
            Note over Z: error line, connection closed
        end
    end
```

## Buy

The first failing check answers `0x3004` with its code, after one `debug` line
`purchase refused (0x<code>): <reason>`; the connection stays open. The order is the original's (Z04 §2.1).

| # | Check | Code | Client |
|---|---|---|---|
| 1 | the player's stance is not 1 or 2 | `0x204` | nothing (Z04-B6) |
| 2 | no open merchant within 1000 units of where it opened | `0x203` | nothing |
| 3 | the item ID has no item | `0x203` | nothing |
| 4 | the level is below `BuyDemandLv` | `0x211` | a message (the level needed) |
| 5 | the item is not on the merchant's shop list | `0x203` | nothing |
| 6 | the good is not sold for cen (`Zone.Shop.price/1`: a row in `ItemMoney.shn`, `BuyGToken`, `BuyFame`, `BuyGBCoin`, no `BuyPrice`) | `0x203` | nothing |
| 7 | the lot of a stackable good is 0 | `0x203` | nothing |
| 8 | `BuyPrice` × lot is above the cen | `0x203` | nothing |
| 9 | a bind item while the inventory holds one | `0x20D` | a message (a bind item is owned) |
| 10 | the class cannot be created (`Zone.Items.fresh/2`) | `0x203` | nothing |
| 11 | no stack with room and no empty cell | `0x20A` | a message (inventory full) |

A purchase sends `0x1033` (the new cen), `0x3001` (the cell, `exchange` = `location`) and `0x3004 {0x201}`.

## Sell

The first failing check answers `0x3005` with its code, after one `debug` line `sale refused (0x<code>): <reason>`;
the connection stays open. The client shows "Bound item cannot be sold." for `0x38F` and "Failed to sell the item."
for every other refusal.

| # | Check | Code |
|---|---|---|
| 1 | the player's stance is not 1 or 2 | `0x382` |
| 2 | no merchant is open | `0x382` |
| 3 | the slot is 48 or above | `0x384` |
| 4 | the cell is empty, holds an unknown item or an unreadable instance | `0x383` |
| 5 | the belong row forbids the sale (`NoSell`), or `BT_Inx` dangles | `0x38F` |
| 6 | the instance's lot is above `MaxLot` | `0x385` |
| 7 | the player is farther than 1000 units from where the merchant opened | `0x382` |
| 8 | the item has no `SellPrice` | `0x383` |
| 9 | the lot is 0 | `0x383` |
| 10 | the cen would exceed 9,223,372,036,854,775,807 | `0x383` |

The belong row is the row of the item's `BT_Inx`, or row 0 when that row binds on wearing (`PutOnBelonged` 1) and
the instance is not bound (`Zone.Items.belong/2`, Z04 §1.3). A sale pays `SellPrice` × lot and sends `0x1033`,
`0x3001` (the cell with the rest of the lot, or empty), `0x305C` (the buy-back entry, only at an `Item` or `Weapon`
merchant) and `0x3005 {0x381}`. The sold instance enters the buy-back list of the connection
([`buy-back.md`](buy-back.md)) at every merchant.

## Lot and target cell

The lot of a stackable item (a class with a lot on the wire) is capped at `MaxLot` before the price is checked; any
other item counts one, whatever lot the client sent. The purchase goes onto the first stack of the same item in the
inventory (slot order) with room for the whole lot (`lot + bought ≤ MaxLot`); a stack that is already over `MaxLot`
is never a target. Without one it goes into the first empty cell of the 48-cell inventory (`Zone.Items.first_empty/1`;
an unknown item or an unreadable instance keeps its cell).

A sale of a lot at or above the instance's, or of any lot of an item that does not stack, sells the whole instance
and empties the cell; a smaller lot sells that part and leaves the rest.

## The fresh instance

`Zone.Items.fresh/2` is the one creation path of an instance (Z11 §4.3): a stackable item gets the lot; a weapon,
armor, shield, boots, amulet or bracelet is identified without options (option flag 1, as the captured purchase); a
bind item gets one empty portal; an amount item its `MaxLot`; the other classes their default. Mounts, costume
weapons and shields, furniture, pets, capsules and cards need tables a later milestone loads: they are not created,
and a purchase of such a good answers `0x203` (in the 2016 data 69 furniture, 27 mounts and 1 capsule).

## Failed write

A purchase the database cannot write (scenario 21b, capture-validation §21.1) answers `0x3004 {0x206}`, changes
nothing and writes one `error` line `purchase failed: character <id>, item <item>, database failure` after the
`Persistence: the database failed in buy_item` line; the connection stays open and a later purchase works. A
purchase whose stored cen or cell differs from the item state closes the connection with one `error` line
(`purchase failed: …, the item state differs from the database`). Every failed sale closes the connection with one
`error` line (`sale failed: character <id>, item <item>, <reason>`).

## Differences from the original

- Z04-B1 fixed: a sale without an open merchant answers `0x3005 {0x382}`; the original answered `0x3004 {0x203}`,
  which the client ignores.
- No reservation or lock of the merchant or the item: the connection is the only writer of its item state.
- The fame `0x106F` and the gamble coins `0xBC04` after a purchase are not sent (Pinata has neither).
- The lot is capped at `MaxLot` before the price check (the original checks the uncapped lot).
- A lot 0 of a stackable good and a sale with lot 0 are refused (`0x203`, `0x383`); the original wrote a purchase
  or sale of nothing (Z04 §2.1, §2.4). A lot 0 of a good that does not stack buys one.
- An unknown item ID, and a sale of an empty cell, an unknown item or an unreadable instance are answered (`0x203`,
  `0x383`); the original sent nothing.

## Game log

A purchase writes one row `item_bought` and a sale one row `item_sold` in the same transaction
([`../persistence.md`](../persistence.md), "Game log"): the character, the map, the item key and ID, the lot
(`count`), the cen change and the cen after it, and `details` with box, slot, the lot after the purchase
(`lot_after`) or left after the sale (`lot_left`) and the merchant's mob name.
