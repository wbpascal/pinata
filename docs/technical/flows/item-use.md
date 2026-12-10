# Flow: item use

How the client's "use item" request `0x3015 {slot, box}` consumes a potion and heals the player (`Zone.Handler`,
`Zone.Flow`, `Zone.ItemUse`, `Zone.Items`, `Zone.Presence`, `Zone.MapInstance`, `Persistence.use_item/1`,
`GameData.ItemUseEffect`, `GameData.ActiveSkill`). The Zone connection holds the item state of its character
(`Zone.Items`, ADR 0015) and the cooldowns of the use skills in its state field `cooldowns`.

`Zone.ItemUse` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:item_use`), the first item flow:
`Zone.ItemUse.packet/2` takes `0x3015` in step `:in_world` and names its target from the item state (an instance, an
empty cell, a box or a slot out of range); `Zone.ItemUse.perform/1` reads the live player, runs the checks
(`Zone.ItemUse.check/5`, pure), writes the use and heals on the map instance; `Zone.ItemUse.result/2` takes one piece
from the item state, sets the cooldown and sends the answer. `0x3019` (abort) is accepted and does nothing.

Packets (Z04 §6.1, §6.2): `0x3015 NC_ITEM_USE_REQ {u8 invenslot, u8 invenType}`; `0x3016 NC_ITEM_USE_ACK {u16 error,
u16 useditem, u8 invenType}` (`useditem` is `0xFFFF` until the cell was found, `invenType` echoes the request);
`0x3019 NC_ITEM_USEABORT_CMD` (empty, client to server); `0x301A NC_ITEM_USECOMPLETE_CMD` (empty, server to client).

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant D as Database
    C->>Z: 0x3015 {slot, box}
    Note over Z: packet/2: the target from the item state
    Z->>M: player(handle)
    M-->>Z: the live player (map, level, class, HP, SP, maxima)
    Note over Z: check/5: map, cell, level, lot, box, type, class, effect, cooldown
    alt a refusal
        Z->>C: 0x3016 {code, item or 0xFFFF, box}
    else a consumable whose effect is not built
        Note over Z: debug line: item use refused: item <id> (<InxName>) has no use effect in this version
        Z->>C: 0x3016 {0x704, item, 9}
    else a potion
        Z->>D: use_item: lot - 1 (or delete at lot 1) and the game log row item_used, one transaction
        alt the stored row differs, or the database failed
            D-->>Z: {:error, :mismatch | :database}
            Note over Z: close, one error line; nothing sent
        else
            D-->>Z: :ok
            Z->>M: heal(handle, hp, sp)
            alt the map instance is dead, or does not answer in 5 s
                Note over Z: close, one warning line (map instance lost / map instance did not answer), nothing sent
                Note over Z, D: the piece stays spent, the row item_used stays
            else
                M-->>Z: 0x240E (HP changed) and 0x240F (SP changed)
                Note over Z: items: one piece less; cooldowns[use skill] = now + DlyTime
                Z->>C: 0x301A
                Z->>C: 0x3016 {0x700, item, 9}
                Z->>C: 0x3001 {cell, cell, item with the new lot or 0xFFFF}
                Z->>C: 0x240E {hp, hpchangeorder} / 0x240F {sp}
            end
        end
    end
    C->>Z: 0x3019
    Note over Z: nothing
```

## Checks

In the order of the original (`sp_NC_ITEM_USE_REQ` @ FUN_005416b0, then `sp_ItemUseReq_Inven` @ FUN_0053f5e0). Every
refusal answers `0x3016 {code, item, box}`; the connection stays open and nothing is written.

| # | Check | Code | Client text | Source |
|---|---|---|---|---|
| 1 | `FieldList.CanItem` of the player's map is 0 (or the map has no row) | `0x710` | "… cannot be used in this area." | FUN_005416b0 |
| 2 | box not 8 or 9; in box 8 a slot above 29 | `0x702`, item `0xFFFF` | "You cannot use this." | FUN_005416b0 |
| 3 | empty cell, unknown item, unreadable instance | `0x703`, item `0xFFFF` | (none) | FUN_0053f5e0 |
| 4 | level below `ItemInfo.DemandLv` | `0x708` | level too low | FUN_0053f5e0 |
| 5 | lot above `ItemInfo.MaxLot` | `0x702` | "You cannot use this." | FUN_0053f5e0 |
| 6 | box 8: the equipment has no item action | `0x722` | (none) | FUN_005416b0 |
| 7 | `ItemInfo.Type` not EXH (1) | `0x704` | "The selected item is not usable." | FUN_0053f5e0 |
| 8 | `UseClassTypeInfo` forbids the class | `0x709` | class may not use it | FUN_0053f5e0 |
| 9 | the use would change nothing (can-use) | `0x713` | "The selected item does not have any effect when used." | `UseItemByTable::uib_CanUseItem` @ FUN_005981e0, `sp_CanUseItemCheck_ByTable` @ FUN_0056eae0, Z31 §2.2 |
| 10 | no use skill, or the use skill in its cooldown | `0x70D` | "Cannot use the item yet." | FUN_0053f5e0 |

Between 8 and 9 the effect row decides what is built: an `ItemUseEffect` row named by the item's `InxName` whose
`ItemIndex` reference resolves to this item, with only the effects HP up (0), SP up (1), both (7) and none (6)
(`GameData.ItemUseEffect.potion?/1`). Every other consumable answers `0x704` with one `debug` line and nothing is
consumed. An item that is not EXH answers `0x704` at check 7 without a line; the seven quest-type rows of
`ItemUseEffect` (`Q_KingChoco`, `Q_LChoco`, `Q_Fchoco`, `Q_ShutianApple`, `Q_EasterEgg`, `Q_PumpkinPudding`,
`Q_Turkey`) end there, as in the original, so 44 items heal.

Can-use (check 9): usable when one of the three effects would change something: HP up needs HP below `max_hp`, SP
up needs SP below `max_sp`, both needs either, none never. So a full-HP player gets `0x713` even inside the cooldown.

## The heal

`UseItemByTable::uib_Effect` @ FUN_00599f10 calls `so_ply_ItemEffect` @ FUN_0059c730 for the effects A, B and C in
order: HP up calls `so_Heal(value)` (@ FUN_00559ab0: HP + value × `HealRate` ‰ / 1000, capped at the maximum HP; the
heal rate is a stat of milestone 4, here 1,000 ‰), SP up calls `so_GainSP(value)` (capped at the maximum SP), both
calls each with 99,999. Pinata sums the gains of the three effects and heals once (`Zone.MapInstance.heal/4`): a
value below its maximum rises by the gain up to the maximum, a value at or above it stays.

The maxima are `max_hp` / `max_sp` of `Zone.Player`: the HP and SP the map entry sends, the stored values of the
first map entry of the connection chain, until milestone 4 computes real maxima. `0x240E {hp, hpchangeorder}` goes out
only when the HP changed, with the player's `hp_order` one higher (1 after every arrival, so the first heal sends 2;
Z09 §2.4); `0x240F {sp}` only when the SP changed. The capture's orders (0x35, 0x40) count the HP changes of combat
and are not reproduced.

## The write

`Persistence.use_item/1` runs one transaction (`Persistence.ItemOperation`): the instance with the expected key,
owner, box 9, slot and lot gets lot − 1, or is deleted at lot 1, and one game log row `item_used` is written (`count`
1, `details` `{"lot_after": n}`). A row that differs (`{:error, :mismatch}`) or a database failure closes the
connection with one `error` line (`item use failed: character <id>, item <id> in slot <n>: the stored item differs
from the item state` / `…: database failure`); nothing is sent and the item state is unchanged. The heal runs after
the commit, and every packet is sent after it; the original sends `0x301A` before its database answer.

## A map instance that fails after the write

The heal is a second step after the commit. A map instance that is dead, or dies during the heal, gives
`{:error, :map_lost}`; one that is alive but does not answer in 5 s gives `{:error, :map_timeout}`
(`Zone.Presence`). `Zone.Handler` closes the connection with its one `warning` line (`Zone: connection closed: map
instance lost` or `... map instance did not answer`) and nothing is sent. **The piece stays spent**: the lot is one
lower (or the instance deleted) and the game log row `item_used` stays. There is no put-back.

- A dead map instance took the live player with it; the HP since the last save are lost with or without the heal
  (game log row `world_lost`).
- A silent map instance has the heal in its mailbox. When it runs again and the player is still on it, the player
  is healed after all; a leave that the map instance answers after it saves the healed HP
  ([`leave-world.md`](leave-world.md)).

Why the order stays (issue 237):

- ADR 0015: an item operation is written first. With the heal first, a failed write or a heal request taken up
  late would heal without spending a piece: the server would give value without its price.
- No order saves the heal of a dead map instance: a heal applied a moment before the crash is lost as well.
- The write cannot move into the map instance: database work would block a process shared by every player of the
  map.
- The original uses the item in memory in one process (`uib_Effect`, Z04 §6.1) and writes to its database
  afterwards; it has no such gap and nothing to copy.
- Item drop has the same rule ([`ground-items.md`](ground-items.md): no put-back when the map instance fails after
  the delete), and soul stones too ([`soul-stones.md`](soul-stones.md), "Use").

The administrator finds the case as an `item_used` row of the character followed by the close line of its peer.
The flow test reaches the gap with `TestMapFailure` (`test/support/test_map_failure.ex`), a stand-in that hands
the read of the live player to the map instance and fails at the heal.

## The cooldown

A successful use sets `cooldowns[<use skill>]` to now plus the skill's delay: the use skill is
`ItemInfo.ItemUseSkill`, looked up by name in `ActiveSkill` (the last row wins), the delay its `DlyTime` in
milliseconds (`UsePotion`: 3,000). A use of an item with the same use skill before that time answers `0x70D`. A
refused use starts nothing. Time is `Clock.monotonic_time/1` and there is no timer. The field is emptied at every
`0x1803`, so a map change and a new login forget it.

## Absent

Not built until their state or milestone exists: the mode check (`0x701`), the gamble game, the inventory and cell
locks (`0x70A`), fear, "already casting" (`0x70E`), the PK-KQ rule, the Lua use triggers, a cast time, the broadcast
`0x3029`, the heal rate, the inventory size (a slot beyond it in box 9 answers `0x703`, not `0x702`), the item action
cooldowns `0x482C`. Effects not built: abstate rows and removals of `ItemUseEffect`, action items, skill scrolls,
mounts, pets, house items, chests, capsules, the `AmountHP` / `AmountMP` potions of `ItemUseFunction` (not loaded),
firecrackers, recall scrolls.

## Captures

`26_11_15_21_items-drop-split-storage-use-shop` (capture-validation §19.6; transcript
`test/replay/transcripts/26_11_15_21_items-drop-split-storage-use-shop.txt`): file lines 864/865 a use at full HP
(`C 0x3015 0009`, `S 0x3016 1307ac0d09`); lines 2321 to 2325 a stack of 13 (`0x301A`, `0x3016 0007ac0d09`,
`0x3001 00240024ac0d0c`, `0x240E 790200003500`); lines 2775 to 2780 the last potion of slot 2 (`C 0x3015 0209`,
`0x301A`, `0x3016 0007ac0d09`, `0x3001 02240224ffff`, `0x240E`). Item 3500 is `BestLowHpPotion` (HP up 250). The
socket test `test/item_use_test.exs` compares these bytes; the flow test is `test/zone/item_use_test.exs`.
