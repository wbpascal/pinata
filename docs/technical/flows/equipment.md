# Flow: equip, ring equip and unequip

How the client wears and takes off items: `0x300F NC_ITEM_EQUIP_REQ {slot}`, `0x3010 NC_ITEM_RINGEQUIP_REQ {slot,
equip}` and `0x3012 NC_ITEM_UNEQUIP_REQ {slotequip, slotinven}` (`Zone.Handler`, `Zone.Flow`, `Zone.Equip`,
`Zone.Items`, `Zone.Presence`, `Zone.MapInstance`, `Zone.Equipment`, `Persistence`). The answers are `0x3011
NC_ITEM_EQUIP_ACK {error}` (also the success answer of an unequip, Z05-B2 kept) and `0x3013 NC_ITEM_UNEQUIP_ACK
{error}` (refusals of an unequip only). Decided in issue 162, built in issue 190; sources: `sp_NC_ITEM_EQUIP_REQ` @
FUN_0052b8d0, `sp_NC_ITEM_RINGEQUIP_REQ` @ FUN_0052c5b0, `sp_NC_ITEM_UNEQUIP_REQ` @ FUN_0053a990, Z04 §5, Z05 §1.5 and
§5.1, Z18 §4.2, capture-validation §7.6.1 and §31.6.

`Zone.Equip` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:equip`) and owns the state field
`items` (`Zone.Items`). `Zone.Equip.packet/2` hands the request with the item state to `Zone.Equip.perform/1`. That
reads the live player (level and class) from the map instance, decides with the pure `plan_equip/4`, `plan_ring/5` or
`plan_unequip/3`, makes the one `Persistence` call (`Persistence.change_equipment/3`, one transaction) and gives the
map instance the new equipment look (`Zone.Presence.equip/3`, `Zone.MapInstance.equipment/4`). `Zone.Equip.result/2`
replaces the item state and sends the answer. The tag is in `@map_call_tags` of `Zone.Handler`.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant P as Persistence (database)
    participant M as Map instance
    participant O as Other client in sight
    C->>Z: 0x300F {slot} / 0x3010 {slot, equip}
    Z->>M: current player (level, class)
    M-->>Z: the live player
    Note over Z: plan_equip / plan_ring against the item state
    alt refused
        Z->>C: 0x3011 {code}
        Note over Z: one debug line, nothing written
    else equip
        Z->>P: change_equipment (item, replaced piece, conflicting pieces, bind)
        Note over P: one transaction: guarded statements, one item_moved row per instance that changes box
        P-->>Z: :ok
        Z->>M: equipment(handle, look, changes)
        M->>O: 0x1C02 .. 0x1C05, one brief per changed slot
        M-->>Z: :ok
        Z->>C: 0x3001, 0x3002 per piece that comes off
        Z->>C: 0x3002 {target slot}, 0x3001 {the cell of the item}
        Z->>C: 0x3011 {0x281}
    end
    C->>Z: 0x3012 {slotequip, slotinven}
    alt refused
        Z->>C: 0x3013 {code}
    else unequip
        Z->>P: change_equipment
        P-->>Z: :ok
        Z->>M: equipment(handle, look, [{slot, :empty}])
        M->>O: 0x1C04 {slot}
        M-->>Z: :ok
        Z->>C: 0x3002 {slot, empty}, 0x3001 {inventory cell}
        Z->>C: 0x3011 {0x281}
    end
    alt the transaction fails (the stored items differ, or a database failure)
        P-->>Z: {:error, :mismatch | :database}
        Note over Z: close, one error line "equipment change failed: character <id>, ..."; nothing sent
    end
    alt the map instance is gone after the write
        M--xZ: dead or silent
        Note over Z: close, "map instance lost" / "map instance did not answer"; the change is stored, the next map login reads it
    end
```

An expired or KQ worn piece leaves through `Zone.Removal` ([`item-removal.md`](item-removal.md)) with the same
`Zone.Presence.equip/3` and the same `0x1C04` to the players in sight.

## Checks

`0x300F`, in the order of `Zone.Equip.plan_equip/4`:

| # | Check | Code |
|---|---|---|
| 1 | step `:loading` (the only state "not in the world") | `0x282` |
| 2 | slot ≥ 192, or an empty cell | `0x283` |
| 3 | an unknown item or unreadable instance in the cell | `0x284` |
| 4 | `UseClass` row missing (dangling reference) or forbids the character's class | `0x285` |
| 5 | level below `DemandLv` minus the value of the first random option 13 of the attribute (when the value is below `DemandLv`) | `0x285` |
| 6 | no `ItemServerEquipTypeInfo` row for `ISET_Index`, or no slot with a 1 in it | `0x283` |
| 7 | `BT_Inx` row missing (dangling reference; there is no fallback to belong row 11) | `0x285` |
| 8 | the weapon skin and two-hand rules (below) | `0x293` |
| 9 | an unknown or unreadable occupant of the target slot or of a slot the item covers | `0x284` |
| 10 | fewer free inventory cells (box 9, slots 0 to 47) than pieces that must come off | `0x28e` |

The weapon skin and two-hand rules (check 8), with "empty" meaning no occupant and "one-handed" meaning `TwoHand` 0;
an unknown or unreadable occupant counts as occupied and not one-handed:

- slot 10: slot 13 empty or one-handed;
- slot 29: slots 13 and 12 empty or one-handed;
- slot 13 and the item two-handed: slots 10 and 29 empty;
- slot 12 and the item two-handed: slot 29 empty;
- a weapon whose `WeaponType` is not 0 or 16 into slot 10, 11, 12 or 13: the weapon of the paired slot (`10: 11, 13`,
  `11: 10, 12`, `12: 13, 11`, `13: 12, 10`; the first that is occupied) must have the same `WeaponType` and the same
  `TwoHand`, or `WeaponType` 0 or 16. An empty pair or an unreadable occupant passes.

`0x3010` (`plan_ring/5`): slot ≥ 192 or an empty cell `0x283`, `equip` not 15 or 16 `0x283`, then the checks 3, 4 and
7 of the table, the level check without the option 13 reduction, then the slot of check 6 must be 15 or 16 and
`ItemInfo.Type` must be `:equ`, else `0x283`. The item goes to the finger the client named. No conflicts, no `0x293`.
The target occupant is the replaced piece (`0x284` when unreadable).

`0x3012` (`plan_unequip/3`): slotequip ≥ 30 or slotinven ≥ 48 `0x2c2` (as the 2016 binary; the issue names only
`0x2c4`, which is also the code of the two next refusals), an empty equipment slot or an unreadable piece `0x2c4`, an
occupied inventory cell `0x2c4`; step `:loading` `0x2c2`. A refusal of an unequip answers `0x3013`, every other
refusal `0x3011`. A refusal writes one `debug` line and keeps the connection open.

## The slot table

`ItemInfoServer.ISET_Index` names a row of `ItemServerEquipTypeInfo.shn` ([`../tables.md`](../tables.md)): one column
per equipment slot, 0 (not touched), 1 (the item goes into this slot) or 2 (the item also covers this slot).
`ISET_Index` is not a declared reference (an index without a row means "no slot", as in the original).

- **The slot** is the first slot with a 1 in the row whose cell is empty, else the first slot with a 1
  (`eec_EquipLocation` @ FUN_00460ff0). Two rings go to 15 and then 16; with both worn the first ring is replaced.
- **The piece in the slot** is replaced: it goes to the inventory cell the item came from (an exchange of the two
  cells).
- **Conflicts**, in this order: every worn piece in a slot with a 2 in the item's row, ascending
  (`eec_ConflictWithNewEquip` @ FUN_004611c0), then every other worn piece whose own row has a 2 in the target slot or
  has no row (`eec_ConflictWithOldEquip` @ FUN_00461360). The two-hander (row 22: 1 in 12, 2 in 10) takes the shield
  off; a shield with a two-hander worn takes the two-hander off; the bow (row 23: 1 in 10, 2 in 12) takes the sword
  off. A skipped occupant (`:unknown`, `:invalid`) in a covered slot refuses (`0x284`); in the scan of the worn pieces
  that cover the new slot it is passed over.
- **Free cells:** the n-th conflict goes to the n-th empty cell of box 9, slots 0 to 47, ascending, taken from the
  item state as it is (the cell of the item is occupied and never chosen). Too few cells: `0x28e` before the
  database.

## Bind on equip

An item whose belong row (`BT_Inx`) has `PutOnBelonged` 1 and whose attribute is not bound is bound in the transaction
of its first successful equip: `Persistence.change_equipment/3` sets the `attributes` of that instance with the bound
flag in its last statement. The `0x3002` and the item state carry the flag. A refused equip never binds; a bound item
binds nothing again. The original binds at request time and keeps the flag when the equip fails afterwards; Pinata
does not copy that.

## Packets

Wearer, in the captured order (capture-validation §31.6): for each piece that comes off `0x3001` (its new inventory
cell) and `0x3002` (the emptied slot); then `0x3002` (the new content of the target slot) and `0x3001` (the item's old
cell: the replaced piece, or empty); then `0x3011 {0x281}`. The two-hander with sword and shield: `0x3001`, `0x3002`,
`0x3002`, `0x3001`, `0x3011`. An unequip: `0x3002` (empty slot), `0x3001` (the item in its inventory cell),
`0x3011 {0x281}`. The wearer gets no brief (`0x1C02` to `0x1C05`).

Others in sight (`Zone.MapInstance.equipment/4`, `Zone.Equipment.change_briefs/2`): one brief per changed slot in the
order of the changes, by the `ItemInfo` class of the item: `0x1C05` weapon (the slot is written, Z18-B10 fixed: the
capture shows `0xFF` or `0`), `0x1C03` armour, boots and shield, `0x1C02` decoration and costumes, nothing for an
amulet or bracelet, `0x1C04` for a slot that is emptied. The two-hander over a shield sends `0x1C04` for the shield,
then `0x1C05`. Only players in mode 1 that are shown the wearer get them; a wearer in mode 0 (hidden) reaches nobody.
The map instance stores the new look, so a player that comes into sight later sees it in `0x1C06` / `0x1C07`.

## Game log

One row `item_moved` per instance that changes box (`details` `{"from_box", "from_slot", "to_box", "to_slot"}`): one
for an equip into an empty slot and for an unequip, two for a replacement, three for the two-hander. Becoming bound
writes no row ([`../persistence.md`](../persistence.md)).

## Server log

| Line | Level |
|---|---|
| `Zone: equip refused: character <id>, <reason>` / `Zone: unequip refused: character <id>, <reason>` | `debug` |
| `Zone: equip dropped: not on the map` (the player was gone before the write) | `debug` |
| `Zone: connection closed: equipment change failed: character <id>, the stored items differ from the item state` / `… database failure` | `error` (close) |
| `Zone: connection closed: map instance lost` / `map instance did not answer` | `warning` (close) |
| `Zone: dropped a known but unbuilt packet 0x3050` (by `Net.Connection`) | `debug` |

## Decisions

- An unknown or unreadable occupant in the request's cell, the target slot or a covered slot refuses with `0x284`;
  an unequip of one answers `0x2c4`.
- A dangling `BT_Inx` refuses with `0x285`, as a dangling `UseClass` does (issue 160, point 6).
- Z05-B2 kept: the unequip answers `0x3011 {0x281}`. Z18-B10 fixed: `0x1C05` carries the slot.
- The lock codes of the original (`0x282` for a locked cell, `0x292`) cannot occur: Pinata has no cell locks.
- The original binds at request time; a refusal never binds here.
- No capture contradicted a decision.

## Not built

Side effects of the original that wait for their milestone ([`../../roadmap.md`](../../roadmap.md)):

| Side effect | Milestone |
|---|---|
| abort of a cast | 4 |
| save of the weapon title | 6 |
| stop of a bash | 4 |
| dismount | 9 |
| auto-pick switched off | 9 |
| set item check | 4 |
| view slots (the GM preview `&vie`) | 7 |
| abstate match | 4 |
| decoration check | 4 |
| the `0x1035` after a change (stats) | 4 |
| mini-monster equip `0x3050` (a known opcode, dropped with one `debug` line) | 9 |

Dropping a worn item is not built either: `Zone.Drop` still refuses it with `0x302` ([`ground-items.md`](ground-items.md)).
