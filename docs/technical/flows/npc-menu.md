# Flow: NPC menu and the open NPC

How a click on an NPC opens the NPC menu of the client, runs the role of the NPC and opens a shop window
(`Zone.Handler`, `Zone.Flow`, `Zone.NpcMenu`, `Zone.Shop`, `Zone.Presence`, `Zone.MapInstance`, `Zone.Link`,
`GameData.NpcItemList`). The Zone connection holds at most one open NPC in its state field `npc`: the handle, the mob
name, the role and the player's position at opening.

`Zone.NpcMenu` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:npc`): `Zone.NpcMenu.packet/2`
checks `0x200A`, `0x201D` and `0x200B` in step `:in_world`, `Zone.NpcMenu.perform/1` asks the map instance for the
NPC and the live player, `Zone.NpcMenu.result/2` sends the NPC menu or runs the role. `Zone.Shop` (pure) builds the
goods of a merchant from its shop list and the window packet. A click on a Gate NPC is handed to `Zone.Link.click/3`
(the gate menu `0x3C01`, [`map-change.md`](map-change.md)). `Zone.Handler` adds the range check `Zone.NpcMenu.watch/1`
to every move and stop packet.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    C->>Z: 0x200A {npc handle}
    alt an NPC is open
        Z->>M: player(handle)
        M-->>Z: the live player
        Note over Z: within 1000 units of where it opened: ignored, nothing sent (P02-B31 fixed)
    end
    Z->>M: npc(handle, npc handle)
    alt no shown NPC within 1000 units
        M-->>Z: :error
        Note over Z: nothing sent (an open NPC out of range is cleared)
    else NPCMenu 0
        M-->>Z: the NPC and the player's position
        Note over Z: the role runs at once (below)
    else NPCMenu 1
        M-->>Z: the NPC and the player's position
        Z->>C: 0x201C {mob id}
        Note over Z: npc = asked (NPC, position)
        C->>Z: 0x201D {1}
        Z->>M: player(handle)
        M-->>Z: the live player
        Note over Z: farther than 1000 units from where the menu opened: nothing, npc cleared
    end
    alt merchant with a shop list
        Z->>C: 0x3C0B / 0x3C09 / 0x3C0A {itemnum, npc handle, {slot, item}[]}
        opt Item or Weapon merchant and a non-empty buy-back list
            Z->>C: 0x305B {count, entries} (buy-back.md)
        end
        Note over Z: npc = open (handle, mob name, role, position)
    else Merchant SoulStone with a level row
        Z->>C: 0x3C05 (Zone.SoulStone.click/3)
        Note over Z: npc = open (handle, mob name, :soul_stone, position)
    else Gate
        Z->>C: 0x3C01 (Zone.Link.click/3)
    else every other role
        Note over Z: nothing sent
    end
    C->>Z: 0x2017 / 0x2019 / 0x2012
    Z->>M: move / stop
    Z->>M: player(handle) (only while an NPC is asked or open)
    Note over Z: farther than 1000 units: npc cleared
    C->>Z: 0x200B
    Note over Z: npc cleared, nothing sent
```

## Steps

1. **Click** (`0x200A`, step `:in_world`): when an NPC is open and the live player stands within 1000 units of where
   it opened, the click is ignored: nothing is sent, the open NPC stays. Otherwise the map instance steps the
   player's mover to now and checks that the handle is a shown NPC within 1000 units (dist² ≤ 1 000 000, Z02 §6.2);
   otherwise nothing is sent. An NPC row with `NPCMenu` other than 0 answers `0x201C {mob id}` (the `MobInfo.ID` of
   its appear element) whatever its role, and the connection remembers the asked NPC and the player's position; a
   new click replaces it. With `NPCMenu` 0 the role runs at once.
2. **Answer** (`0x201D`): `{1}` runs the role of the asked NPC when the player stands within 1000 units of where the
   menu opened; farther, the asked NPC is dropped. Any other answer byte is ignored and the menu stays pending.
3. **Role**: the table below. A merchant with a shop list becomes the open NPC and its window is sent.
4. **End**: `0x200B` clears the open NPC. A map change (`Zone.Link`) clears it. Every place that clears or replaces
   the NPC of a connection that stays open calls `Zone.NpcMenu.closed/1`, which also drops the account storage of the
   item state (`Zone.Items.close_storage/1`: the cells of box 6 and `storage_cen`). A move or stop packet while an NPC is
   asked or open checks the live position; farther than 1000 units from where it opened clears it. There is no timer.

A later flow that needs an open NPC (buy, sell, storage) passes `state.npc` in its request and calls
`Zone.NpcMenu.open_in_range/2` with the live player in its `perform/1`; it matches the role of the result. A flow
that opens an NPC itself (the soul stone window) sets the open NPC with `Zone.NpcMenu.opened/4`.
The shop uses this check ([`shop.md`](shop.md)); the soul stone window and the account storage
([`storage.md`](storage.md)) set the open NPC with `Zone.NpcMenu.opened/4`.

## Roles

| Row | Answer |
|---|---|
| `Merchant` `Item` or `WeaponTitle` with a shop list | `0x3C0B`, the open NPC |
| `Merchant` `Weapon` with a shop list | `0x3C09`, the open NPC |
| `Merchant` `Skill` with a shop list | `0x3C0A`, the open NPC |
| a merchant of these kinds without a shop list | nothing (`debug` line) |
| `Merchant` `SoulStone` | the soul stone window `0x3C05`, the open NPC with role `:soul_stone` ([`soul-stones.md`](soul-stones.md)) |
| `StoreManager` | the account storage `0x3C08` × 4, the open NPC with role `:storage` ([`storage.md`](storage.md)) |
| `Gate` | the gate menu `0x3C01` ([`map-change.md`](map-change.md)) |
| `QuestNpc`, `Guard` | nothing |
| `Merchant Guild`, `NPCMenu …`, `ClientMenu`, `IDGate`, `ModeIDGate`, `RandomGate` | nothing (`debug` line) |

## The shop window

The goods come from the merchant's shop list in `tables/NPCItemList` (`GameData.NpcItemList`), the file or folder named
after its `MobName`, byte for byte. The tabs are the tables named `Tab` plus two digits in ascending name order, or the
one table of a single file. Per tab the rows in ascending `Rec` order: row `p` (from 0) and column `c` (0 to 5) give
the slot `(p * 6 + c) band 0xFF` (`ilo_PacketMake` @ FUN_004c4de0). An empty cell or a name with no `ItemInfo` row
gets no entry but counts its slot. Every good of the list is sent, also those a purchase will refuse. The windows of
Zach (`0x3C0B`) and Blacksmith James (`0x3C09`) equal the capture `26_11_15_buy-equip-storage-sell` byte for byte
(capture-validation §8.1).

At start-up `Zone.Maps` writes one `warning` line per merchant without a shop list and per name with no item:

| Level | Line |
|---|---|
| `warning` | `Zone: merchant <MobName> sells nothing: no shop list in tables/NPCItemList` |
| `warning` | `Zone: shop list of <MobName>: no item named <name>, left out` |

## Log lines

| Level | Line | When |
|---|---|---|
| `debug` | `Zone: NPC click dropped: NPC <MobName> is open` | a click while an NPC is open and in range |
| `debug` | `Zone: NPC click dropped: role <role> <argument> is not built` | the role of a row that is not built |
| `debug` | `Zone: merchant <MobName> on map <map> has no shop list` | a merchant without a shop list |
| `debug` | `Zone: NPC menu answer dropped: no NPC menu is open` | `0x201D {1}` without a pending menu |
| `debug` | `Zone: NPC menu answer dropped: too far from where the menu opened` | `0x201D {1}` farther than 1000 units |
| `debug` | `Zone: open NPC closed: out of range` | a move or stop farther than 1000 units from an open or asked NPC |

A map instance found dead closes the connection with `map instance lost` (`Zone.Handler`); one that is alive but
does not answer a click, an answer or a range check in 5 s closes it with `map instance did not answer`, and the
leave on the way out saves the player if the map instance answers it
([`leave-world.md`](leave-world.md)).

## Differences from the original

- **P02-B31 fixed**: a click on an NPC while a shop is open is ignored. The original switched to the second NPC
  without telling the client, and every buy-back was then refused without a message (capture-validation §20.2).
- **Range**: the original checks the distance to the open NPC when a later request reads it. Here the check also
  runs on every move and stop packet while an NPC is asked or open, and when the next click, `0x201D` or
  `open_in_range/2` reads it; there is no timer.
- **Not built**: the quest
  dialog `0x4401` (milestone 5; the captures answer the click on Blacksmith James with it, the rebuild with
  `0x201C`), script menus `0x2073`. `ItemMerchantInfo`, `MarketIndex` and `City` are not loaded.
