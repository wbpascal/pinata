# Flow: map entry

From an accepted `0x1801` at the Zone (see [`enter-world.md`](enter-world.md)) to the WorldManager burst after `0x1803` (`Zone.Handler`, `Persistence.load_items/3`, `Zone.Items`, `Persistence.load_character/3`, `Zone.Player`, `Zone.MapInstance`, `Zone.MapEntry`, `Zone.Equipment`, `Zone.MapEntry.Placeholders`, `Cluster.Sessions.map_login_done/1`, `WorldManager.Handler`, `WorldManager.Placeholders`, `WorldManager.ServerTime`). The burst is the ordered step lists of `Zone.MapEntry` (issue 88): each step is a function from the player to its packets; the first burst also takes the item state of the connection (`Zone.Items`, the cen and the item boxes). A step is *real* (data of milestone 2), *empty* (a placeholder: the packet at its original position with the data of a character that has none, tagged with the milestone that owns it), or *absent* (not sent; a comment marks its position). Wire order: `docs/protocol/capture-validation.md` §5.1.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant P as Persistence
    participant I as Map instance
    participant M as WorldManager connection (session)
    participant O as Zone connection of a player in sight
    Note over Z: 0x1801 accepted, the ticket redeemed (enter-world.md)
    Z->>P: load_items(world, user_no, character)
    P-->>Z: cen, item instances of boxes 9 and 8 (Zone.Items, held by the connection)
    Z->>P: load_character(world, user_no, character)
    Note over Z,P: the new connection of a map change runs load_items too, and no load_character
    Z->>I: whereis(world, map), then enter(player)
    alt database failure, character not found, no map instance, game data row missing, block data unreadable, map full, no free cell
        Z->>C: 0x1804 {0x142, 0xFF}, close
    else
        I-->>Z: handle 8000..9499, the player in mode 0
        Z->>C: 0x1038 … 0x1802 (first burst)
        C->>M: 0x7004, 0x700C, 0x7C06
        M->>C: 0x7005, 0x700D, 0x7C07 (empty)
        C->>M: 0x581B
        M->>C: 0x581C {server time} (first 0x581B only)
        C->>Z: 0x1803
        Z->>I: login_complete(handle)
        I->>O: 0x1C06 (the entrant's appear packet, sight.md)
        I-->>Z: mode 1, the second burst with the sight exchange
        Z->>M: map_login_done
        Z->>C: 0x10E4 … 0x245F (second burst)
        Z->>C: 0x3001 / 0x3002 per KQ item of boxes 9 and 8 (item-removal.md)
        M->>C: 0x1097, 0x1012, 0x9414, 0x5826, 0x10D9, 0x0849, 0x182A
        C->>Z: 0x200B (no answer), 0x302C, 0x3020
        Z->>C: 0x302D, 0x3021 (empty)
    end
```

`load_items/3` reads the cen and the item instances of inventory (box 9) and equipment (box 8) at every map login (a
first entry and the new connection of a map change); it writes nothing. The connection holds them as a `Zone.Items`
in its handler state; the map instance gets only the equipment look (`Zone.Items.equipment/1`). The items are read
before the character, so a failed read leaves no game log row. `load_character/3` writes the game log row
`world_entered` in its transaction ([`persistence.md`](../persistence.md), "Game log"); a failed entry after it
writes the game log row `world_lost` (`entry_failed`, `Zone.Presence.enter/3`, `Persistence.record_world_lost/3`).
The failed entry of the new connection of a map change does the same.

## First burst: `Zone.MapEntry.login/2`

| Step | Packets | Kind | Milestone |
|---|---|---|---|
| `base` | `0x1038`: the stored character, the cen and the HP and SP soul stone counters of the item state, map, position, direction 90, `admin_level`; fame, stat distribution, power and guard stones, LP, PK values, prison minutes and flags are 0 | real | 2 |
| `shape` | `0x1039` | real | 2 |
| `quest_doing` | `0x103A {id, need_clear 1, 0}` | empty | 5 |
| `quest_done` | `0x103B {id, 0, 12, 0, 0}` | empty | 5 |
| `quest_read` | `0x10CE {id, 0}` | empty | 5 |
| `quest_repeat` | `0x10D7 {id, 0}` | empty | 5 |
| `skills` | `0x103D {0, part_mark 3, 0, id, 0}` | empty | 4 |
| `passives` | `0x103E {0}` | empty | 4 |
| `item_boxes` | `0x1047` for box 9, then box 8 (`Zone.Items.box_packets/1`): one record `{datasize, location, item ID, attribute}` per instance in slot order with its attribute bytes; nothing for an empty box; a new packet once the records reach 8000 bytes or 255 records; flag 1 on the first packet of a box, 0 on later ones | real | 3 |
| – | `0x1047` box 12 (mini-house items); the original sends none for an empty box | absent | 11 |
| `action_box` | `0x1047 {0, 15, 1}` (the original sends box 15 also when it is empty) | empty | 9 |
| `titles` | `0x1049` all 0 | empty | 6 |
| `charged_buffs` | `0x104A {0}` | empty | 9 |
| `party` | `0x1048 {0xFFFF, 0xFFFF}` | empty | 6 |
| `coins` | `0x10DE {0, 1 000 000}` (a character that never used coins) | empty | 11 |
| `quest_reset_time` | `0x441E` four zeros | empty | 5 |
| `map_login_ack` | `0x1802 {handle, parameter block, x, y}`; the parameter block (`Placeholders.parameters/1`) has `Zone.Player.max_hp` / `max_sp` (HP and SP stored when the character entered its first map, kept across map changes), the soul stone maxima `MAXSoulHP` / `MAXSoulSP` of the class level table (`GameData.ClassParam`, 0 without a row; [`soul-stones.md`](soul-stones.md)) and 0 elsewhere | real, parameter block partly empty | 2, soul stone maxima 3, parameters 4 |

## Second burst: `Zone.MapEntry.login_complete/2`

| Step | Packets | Kind | Milestone |
|---|---|---|---|
| `card_collection` | `0x10E4`, `0x10E7`, `0x10EA`, each `{0, 0}` | empty | 11 |
| `equipment_briefs` | `0x1C04` for slots 1 to 29, then per worn item in slot order by `ItemInfo.Class` (`Zone.Equipment.briefs/2`): 5 `weapon` → `0x1C05 {handle, item, upgrade, slot, 0xFFFF, 0xFF}`; 6 `armor`, 7 `shield`, 8 `boot` → `0x1C03`; 10 `decoration`, 26 `cosweapon`, 37 `cosshield` → `0x1C02`; 4 `amulet`, 38 `bracelet` → nothing; any other class → `0x1C04`. A worn instance of an unknown item (no `ItemInfo` or `ItemInfoServer` row, `GameData.item/1`) is not in the look | real | 2 |
| `kq_team_type` | `0x583A {2}` | empty | 10 |
| sight exchange | `0x1C09` / `0x1C07` batches of the standing NPCs and the players in sight, then the `0x1C0B` batches of the ground items in sight with the entrant's pick-up bit (`Zone.Sight.entry/2`, [`sight.md`](sight.md), [`ground-items.md`](ground-items.md)); the others in sight get `0x1C06` | real | 2 (mobs: 4; ground items: 3) |
| – | abstates `0x242A` / `0x1C18` (345, 291 with its reset after 5 s, 728) | absent | 4 |
| `stat_points` | `0x105B {0}` | empty | 4 |
| `move_speed` | `0x203E {WalkSpeed, RunSpeed}` of `ChrCommon` (33, 127) | real | 2 |
| `booth_size` | `0x9010 {5}` | empty | 6 |
| `can_use_revive_item` | `0x182B {1}` (the default of a field map) | real | 2 |
| `connect_from` | `0x2011 {0, "From <address>"}`, only with an admin level | real | 2 |
| – | auto-pick `0x10BD` | absent | 9 |
| `minimon_info` | `0x1123 {0, 0, 12 x 0xFFFF, 12 x 0xFFFF}` | empty | 9 |
| – | title abstates `0x1C18` / `0x2429` | absent | 4 |
| `rest_minute` | nothing: `0x0810` belongs to instance dungeons | real | 2 |
| – | prison `0x7C05` | absent | 11 |
| `admin_level` | `0x10C6 {level}`, only when it is not 0 (the column `characters.admin_level`, see [`gm-commands.md`](gm-commands.md)) | real | 2 |
| `item_action_cooltime` | `0x482C {0}` | empty | 4 |
| `mystery_vault` | `0x10D4 {0}` | empty | 11 |
| `field_attribute` | `0x1827 {FieldList.KQ}` | real | 2 |
| `field_type` | nothing: `0x182C` (field type below 3) belongs to instance dungeons | real | 2 |
| `parameter_refresh` | `0x1035` with 26 parameters (flags `0x10, 0x11, 0x24, 0x12` … `0x1B, 0x00` … `0x03, 0x05` … `0x0D`; `Zone.Player.max_hp` for `0x10`, `max_sp` for `0x11`, 0 else), then `0x240E {hp, 1}`, `0x240F {sp}` (current HP and SP, which `&sethp`, `&setsp` and potions can change), `0x245F {0}` | empty | 4 |

## WorldManager burst and the login-time requests

| Packet | When | Kind | Milestone |
|---|---|---|---|
| `0x7005 {0, 24 zero bytes}` | `0x7004` | empty | 6 (the shortcut bar itself: 0x7032, milestone 4) |
| `0x700D {0, 392 zero bytes}` | `0x700C` | empty | 6 |
| `0x7C07 {0x0DB1, 0}` | `0x7C06` | empty | 11 |
| `0x581C {Unix time, tm}` | first `0x581B` of the session; later ones get nothing; no Kingdom Quest list `0x581D` | real (list: 10) | 2 |
| `0x1097 {0, 0}` | `0x1803` at the Zone | empty | 8 |
| `0x1012 {0}` | `0x1803` | empty | 8 |
| `0x9414` all 0 but part 3 | `0x1803` | empty | 11 |
| `0x5826 {0}` | `0x1803` | empty | 10 |
| `0x10D9 {0}` | `0x1803` | empty | 11 (the roadmap names no owner) |
| `0x0849 {tm, time zone}` | `0x1803`: local time, whole hours to UTC | real | 2 |
| `0x182A {0}` | `0x1803` | real | 2 |
| `0x302D {0, 0}` | `0x302C` at the Zone | empty | 5 |
| `0x3021 {0x1041, 3, 0}` | `0x3020` at the Zone | empty | 9 |
| nothing | `0x200B` at the Zone | real | 2 |

After every `0x1803`, after the second burst, the KQ items of boxes 9 and 8 are removed (`0x3001` / `0x3002` with item `0xFFFF`, [`item-removal.md`](item-removal.md)).

After a map change (`0x1803` on the new Zone connection, or again after `0x1809`) the session sends only `0x5826` and `0x182A`, as in the capture `walk-run-portals` after each of its five changes ([`map-change.md`](map-change.md)).

## Map instance

The player enters in mode 0: it receives nothing and is shown to nobody. `0x1803` sets mode 1 and runs the sight exchange ([`sight.md`](sight.md)). The handle is the next free one from 8000 to 9499, counting on from the last handle given, wrapping to 8000; 1500 players fill the map. The instance monitors the Zone connection and removes its player when it ends, announcing it with `0x1805` to the players in sight; saving and leaving are in [`leave-world.md`](leave-world.md). See [`processes.md`](../processes.md).

## Codes

| Code | Packet | When | Client text |
|---|---|---|---|
| `0x142` | `0x1804` | the player cannot be placed: database failure, character not found, no map instance, a game data row missing, block data unreadable, map full, no free cell around the saved point nor the map's regen point | not checked |

## Log lines

| Level | Part | Line |
|---|---|---|
| `warning` | Zone | `connection closed: map entry failed: <reason>` (`database failure`, `character not found`, `no map instance`, `a game data row is missing`, `block data unreadable`, `map instance full`, `no free cell`) |
| `warning` | Zone | `connection closed: map instance lost`: the map instance died during the entry; no `0x1804` is sent |
| `warning` | Zone | `connection closed: map instance did not answer`: the map instance did not answer the entry in 5 s; no `0x1804` is sent; a late entry is removed by the map instance's monitor of the connection |
| `warning` | Zone | `connection closed: map login complete failed: not on the map` |
| `warning` | Zone | `map login: character <id>: <n> item instances of unknown items not sent`: instances of items without a game data row; the rows stay in the database and their cells stay occupied |
| `warning` | Zone | `map login: character <id>: <n> item instances with unreadable attributes not sent`: stored attributes that do not fit the item's class or do not encode, or a slot outside 0..1023; handled as an unknown item |
| `debug` | Zone, WorldManager | `dropped a known but unbuilt packet 0x<opcode>` (see [`protocol.md`](../protocol.md)) |

A database failure also writes the `error` line of `Persistence`; an unreadable block data file the `error` line of the map instance.

## Original-server bugs

- Z18-B10: the original leaves the slot of `0x1C05` unwritten; we write the slot.
- Z18-B19: `chrregnum` of `0x10E4`, `0x10E7`, `0x10EA` is unwritten in the original; we send 0.
- Z09-B54: the first byte of `0x2011` is unwritten in the original; we send 0.
- P02-B2: the byte of `0x182A` is never written by the original; we send 0.
- P02-B3: the original adds one unwritten byte to `0x302D`; we send 0.
- Z07-B7: the stale `Wizdom` bytes of the parameter block are 0.
- The original writes only bit 0 of the flag of `0x1047`; bits 1 to 7 keep its send buffer (no bug id, Z12 §6.7). We
  send 0.
- Z31-B4: the bytes behind the NUL of a weapon's title are stale in the original; we send 0.

All are masked in replays (`Replay.Masks.global/0`).

## Differences from the original

- The parameter refresh (`0x1035`, `0x240E`, `0x240F`, `0x245F`) ends the `0x1803` answer; the original sends it one tick later. The order on the wire is the same; milestone 4 decides about the tick.
- `0x0810` and `0x182C` are never sent: only plain field maps run in milestone 2.
- `0x7005` and `0x700D` carry no stored option block (`bSuccess` 0); the client then uses its defaults.
- `0x1802` carries the placed point: the map instance puts the player on the nearest free cell of a spiral of 31
  rings at spacing 25 around the saved position (`Zone.Placement`, `FieldMap::fm_Marking`), else around the map's
  `RegenX` / `RegenY` point (an `info` line `Zone: map <map>: no free cell around (<x>, <y>), placed at the regen
  point`), as the original's `so_MapMarking` / `so_MapMarkingAtDefaultCoord`; a character saved on a blocked cell is
  so repaired. Object spacing (25 units from every other object, `so_collesioncheck`) is not built (milestone 4).
- The Kingdom Quest list `0x581D` is not sent (milestone 10). The option pushes `0x7032` to `0x7034` are sent empty after `0x1003` ([`enter-world.md`](enter-world.md)).
- The periodic `0x0849` (every full minute) is not sent; only the first-join copy.
- The level check of `0x1803` (level 0 or above 150 disconnects) is not built.
- No box 12 `0x1047` is sent until milestone 11 (the mini-house items are not loaded; the original creates the
  mushroom house 31000 at a first map login).
- An instance of an unknown item or with unreadable attributes is left out of `0x1047` with a `warning` line; the
  original stops the packet of the box at an unknown item ID.
- An expired instance is in `0x1047` and expires at the first per-minute check ([`item-removal.md`](item-removal.md)); the original lists it too.
- The answers to `0x7004`, `0x700C` and `0x7C06` come in request order; the original's `0x7C07` came between `0x7005` and `0x700D`.

## Not checked

The three real-client checks of issue 88 (the client passes the loading screen and stands on the map; the empty inventory, skill and quest windows open; the shortcut bar is empty), that the real client shows the sent inventory and equipment (issue 185), and the client text of `0x142`.
