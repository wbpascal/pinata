# Flow: character list

From the accepted `0x0C0F` at WorldManager to the list `0x0C14` and the two requests that follow (`WorldManager.Handler`, `WorldManager.World`, `Persistence.list_characters/2`, `WorldManager.Avatar`).

```mermaid
sequenceDiagram
    participant C as Client
    participant M as WorldManager connection
    participant W as WorldManager.World
    participant P as Persistence
    C->>M: 0x0C0F user name, key
    M->>W: take_login(user name, key)
    W-->>M: {:ok, user_no, handle}
    M->>P: list_characters(world, user_no)
    alt database answers
        P-->>M: {:ok, characters}
        M->>C: 0x0C14 handle, AVATAR[n]
    else database fails
        P-->>M: {:error, :database}
        M->>C: 0x0C15 {0x46}
        M->>C: socket closed (once)
    end
    C->>M: 0x0C1F
    M->>P: list_characters(world, user_no)
    M->>C: 0x0C14 (same handle)
    C->>M: 0x080D
    M->>C: 0x080E hour, minute, second (local time)
```

`0x0C1F` and `0x080D` are answered only after the login was accepted; before that they close the socket like any first packet other than `0x0C0F`.

## AVATAR (0x82 bytes)

The same record is sent in `0x1406` after a creation, with two differences: see [`character-create.md`](character-create.md).

| Field | Source |
|---|---|
| `chrregnum` | `characters.id` |
| `name`, `level`, `slot` | `name`, `level`, `slot` |
| `loginmap` | `login_map`, `"RouT"` when `tutorial_state` is 0 (P02-B33) |
| `delinfo` | zero (deleted characters are never listed) |
| `gender`, `chrclass`, `race` | `gender`, `class`, `race` |
| `hairtype`, `haircolor`, `faceshape` | `hair`, `hair_color`, `face` |
| `equip` | 20 `u16`, `0xFFFF` for an empty slot and for a worn item without game data row (its upgrade is 0); table below |
| `upgrade_*` | low 4 bits of `upgrade` of slots 10 (left hand), 12 (right hand), 7 (body), 19 (leg), 21 (shoes); 0 when empty; `upgrade_unused` 0xF |
| `kq_handle` | constant `0xFFFFFFFF` |
| `kq_map_name`, `kq_x`, `kq_y` | `kq_map`, `kq_x`, `kq_y` |
| `kq_date` | `kq_date` in local time: year:4 (low bits), month:4, day:5, hour:5, min:6 in 24 bits little-endian; the next byte holds the seconds (low 6 bits) |
| `need_change_id`, `change_id_init`, `change_id_row_no` | from `rename_right` and `rename_resets_relations`: `0, 0x64, 0` without the rename right; `1, 0, 1` with the right of the basic item; `1, 1, 1` with the right of the premium item. There is no `tCharacterChangeID` table: `nRowNo` is 1 with the right, the number of a first row as in capture 37b ([`character-rename.md`](character-rename.md)) |
| `tutorial_state`, `tutorial_step` | `tutorial_state`, `tutorial_step` |

Equipment slot (`item_instances.slot`, box 8) to index in `equip`:

| Index | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 | 17 | 18 | 19 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Slot | 1 | 24 | 12 | 7 | 10 | 19 | 21 | 22 | 20 | 8 | 27 | 28 | 26 | 11 | 13 | 9 | 17 | 18 | 25 | 29 |

Items in any other slot are not sent.

## Log lines

| Level | Part | Line |
|---|---|---|
| `warning` | WorldManager | `character list: character <id>: worn item <item_id> in slot <slot> has no game data row, not shown`, one per left-out worn item of the 20 look slots and per sent `0x0C14` |

The line is written before the list is sent.

## Session handle

`worldmanager` is a counter per `WorldManager.World`: 0, 1, 2, ... wrapping at 0xFFFF, taken with the reservation. The session joins the `:pg` group `{:wm_handle, handle}`, and the Zone looks the session up by it on `0x1801` ([`enter-world.md`](enter-world.md)). In a replay it goes through the handle map (`:wm_session`).

## Original-server bugs

- P02-B1 (only the first `delinfo` byte is written): fixed, `delinfo` is zero; masked in the replay.
- P02-B7 (two uninitialised bits above the seconds of the Kingdom Quest date): fixed, 0; masked in the replay.
- W05-B10 (a failed list closes twice): fixed, one close.
- P02-B33 (`"RouT"` for a character with `tutorial_state` 0): fixed narrowly, the list still says `"RouT"` and a tutorial skip enters on the stored map ([`enter-world.md`](enter-world.md)).

## Differences from the original

- No newbie / comeback round trip (`0x0C60` to `0x0C64`), no tutorial-skip flag, no `0x0C5F`.
- `nRowNo` of the rename right is 1, not the row number of a `tCharacterChangeID` row (one right per character).
- `nKQHandle` is the constant `0xFFFFFFFF`.
- The list is ordered by slot.
- The handle is a counter.
- A worn item whose ID has no game data row (`GameData.item/1` is `:error`) is left out of `equip` (`0xFFFF`, upgrade 0) and logged. The original copies the stored ID of every equipped row into the AVATAR without a lookup (`GetAvatarInfo`, D02 §3.2), and the Zone look copies it too (`so_briefequipset`, Z12 §6.9); but the owner's own `0x1047` stops at an ID missing from `ItemInfo` (Z12 §6.7), so the original cannot deliver such an item to its owner. No capture has an item without `ItemInfo` row (`test/replay/items_test.exs`), so none shows what the client does with such an ID. The client's `ItemInfo.shn` is the same table as the server's, so an ID without a server row has no client row either. The list therefore agrees with the Zone rule of issue 185 (`Zone.Items`: an unknown item is not sent and is in no look).
