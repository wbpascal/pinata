# Flow: character rename

Two renames: `0x140F` without a right, and the rename by the rename right, which a rename item gives in the world
(`0xB410`) and `0xB409` on the character list spends.

## Rename without a right (`0x140F`)

From `0x140F` at WorldManager to `0x1410` (`WorldManager.Handler`, `WorldManager.CharacterCreate.valid_name?/2`, `Persistence.rename_character/4`). The request is accepted only after the login of the connection (`0x0C0F`); before that it closes the socket like any first packet other than `0x0C0F`. It neither needs nor clears the rename right and writes no game log row.

```mermaid
sequenceDiagram
    participant C as Client
    participant M as WorldManager connection
    participant P as Persistence
    C->>M: 0x140F {slot, name}
    alt invalid name
        M->>C: 0x1410 {slot, name, 0xD1}
    else valid name
        M->>P: rename_character(world, user_no, slot, name)
        alt renamed
            M->>C: 0x1410 {slot, name, 0xD0}
        else not found (empty or out-of-range slot)
            M->>C: 0x1410 {slot, name, 0xD1}
        else name taken
            M->>C: 0x1410 {slot, name, 0xD1}
        else database fails
            M->>C: 0x1410 {slot, name, 0xD1}
        end
    end
```

The connection stays open after every answer.

### Codes of `0x1410`

| Code | Client text |
|---|---|
| `0xD0` | none; the character list shows the new name |
| `0xD1` | "The name cannot be used." (`FUN_00476c70`) |

### Name rules

1 to 16 bytes, no space, not in `BadNameFilter.shn`. The name is unique per world, ASCII letter case ignored; renaming to the own name in another case works. The old name is free at once.

## The rename right

A character holds at most one rename right, in two columns of `characters`: `rename_right` and
`rename_resets_relations` (set with the right by the premium item). Two items give it, both with `MaxLot` 1:

| Item | ID | `ItemFunc` | `rename_resets_relations` | `bInit` on the list |
|---|---|---|---|---|
| Name Change (Basic) | 30175 | 4 `F_ChangeName` | false | 0 |
| Name Change (Premium) | 30176 | 5 `F_ChangeRelation` | true | 1 |

The check is the `ItemFunc`, not the item ID, as in the original.

### Using the item (`0xB410`, Zone)

`Zone.RenameItem` (flow module, [`../flow-modules.md`](../flow-modules.md)), `Persistence.grant_rename_right/3`.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant P as Persistence
    C->>Z: 0xB410 {slot}
    alt loading step (before 0x1803)
        Z->>C: 0xB413 {0x20B1, 0}
    else empty cell, unknown item, unreadable instance
        Z->>C: 0xB413 {0x20B3, 0}
    else ItemFunc not 4 or 5
        Z->>C: 0xB413 {0x1A78, 0}
    else rename item
        Z->>P: grant_rename_right(owner, item, resets?)
        Note over P: one transaction: rename_right false → true,<br/>one taken from the lot, game log rename_right_granted
        alt granted
            Z->>C: 0x3001 {cell, cell, item or 0xFFFF}
            Z->>C: 0xB413 {0x20B0, item id}
        else right already set
            Z->>C: 0xB413 {0x20B9, item id}
        else stored item differs, character gone, database fails
            Z-->>C: close (error line)
        end
    end
```

`0x3001` carries `exchange` = `location` = the inventory cell (`0x2400 | slot`): `0xFFFF` when the lot was 1, else
the item with the lot one lower. The item state of the connection changes only after the transaction succeeded
(`Zone.Items.take_one/2`).

| `0xB413` code | Cause | Client text (Z30 §1.1) |
|---|---|---|
| `0x20B0` | the right was granted | "Name Change activated. You will be given the option to change upon relogging." |
| `0x20B1` | the connection is in the loading step | "Cannot use the item due to an Abnormal State." |
| `0x20B3` | empty cell, unknown item, unreadable instance (also a slot outside the inventory) | the same |
| `0x1A78` | an item that is no rename item | the same |
| `0x20B9` | the character has the right already; the item stays | "Already used the Name change- premium item." |
| `0x20B2`, `0x20B4`, `0x20B5`, `0x20B6` | not sent: a player in the world always has a map, there are no item locks, a stored lot is at least 1, an instance always has item data | |
| `0x20BA` | not sent: there are no guilds yet | |
| `0x20B8` | not sent: a database failure closes the connection | |

Log lines (part `Zone`): `info` `rename right granted: character <id>, item <item id>`; `debug`
`rename item refused: <reason>` per refusal; `error` `connection closed: rename item use failed: character <id>,
<the stored item differs from the item state | character not found | database failure>`.

### The character list

`0x0C14` (`WorldManager.Avatar`) shows the right in `AVATAR.CharIDChangeData`: `{bNeedChangeID, bInit, nRowNo}` is
`{0, 0x64, 0}` without the right, `{1, 0, 1}` with the right of the basic item and `{1, 1, 1}` with the right of the
premium item ([`character-list.md`](character-list.md)). The client offers the rename for a character with
`bNeedChangeID` 1.

### Renaming by the right (`0xB409`, WorldManager)

`WorldManager.Handler`, `WorldManager.CharacterCreate.valid_name?/2`, `Persistence.rename_character_by_right/4`.

```mermaid
sequenceDiagram
    participant C as Client
    participant M as WorldManager connection
    participant P as Persistence
    C->>M: 0x0C1F
    M->>C: 0x0C14 (AVATAR with {1, bInit, 1})
    C->>M: 0xB409 {slot, name}
    alt invalid name
        M->>C: 0xB40C {0x20D3, slot, name}
    else valid name
        M->>P: rename_character_by_right(world, user_no, slot, name)
        Note over P: one transaction: UPDATE … WHERE id = ? AND rename_right = TRUE<br/>(name, name_key, both columns false), game log character_renamed
        alt renamed
            M->>C: 0xB40C {0x20C0, slot, name}
        else name taken or unchanged
            M->>C: 0xB40C {0x20D1, slot, name}
        else no right, empty or out-of-range slot
            M->>C: 0xB40C {0x20C3, slot, name}
        else database fails
            M->>C: 0xB40C {0x20C5, slot, name}
        end
    end
```

The connection stays open after every answer. The right stays on every refusal. The name rules are those of
`0x140F`; "unchanged" means byte-equal to the stored name (the own name in another letter case is accepted).

| `0xB40C` code | Cause | Client text (D02 §14) |
|---|---|---|
| `0x20C0` | renamed, the right spent | "Character name successfully changed." |
| `0x20D1` | the name is taken in the world (any letter case) or unchanged | "The name is already taken by another user." |
| `0x20C3` | no right, an empty or out-of-range slot | a generic text with the number |
| `0x20D3` | invalid name | a generic text with the number |
| `0x20C5` | the database failed | a generic text with the number |

Log lines (part `WorldManager`): `info` `character renamed with the rename right: account <n>, slot <n>`; `debug`
`rename with the rename right refused: <name taken or unchanged | no rename right | no character in slot <n> |
invalid name>`; a database failure has only the `error` line of `Persistence`.

## Original-server bugs

- P02-B42 fixed: a taken name is refused with `0xD1` (and `0x20D1`); the original answered `0xD0` and two characters shared the name (captured in `37b` and scenario 52).
- P02-B34 fixed: `0xB40C` carries the slot of the request; the original sent a stack byte for every code but `0x20C0`.
- Z01-B7 kept: the client shows "Cannot use the item due to an Abnormal State." for every `0xB413` code but `0x20B0` and `0x20B9`; it is a client text.

## Differences from the original

- No Character server (`0x1411` / `0x1412`, `0xB40A` / `0xB40B` are not sent) and no `0xB40F` notice to the zones. The slot is looked up in the database.
- No `0x20BA` (guild master): there are no guilds yet.
- The item field of a refused `0xB413` is 0; the original left it unwritten (stale bytes; FUN_0051b090 sets the length to 6 on every path). Z01 §9 writes the refusal as `{ u16 code }`; the packet is 4 bytes.
- There is no `tCharacterChangeID` table: one right per character in two columns. `nRowNo` is 1 with the right, the number of a first row as in capture 37b.
- `0xB409` checks the name before the right: an invalid name answers `0x20D3` with or without the right; the original checks the right first. The unmodified client offers the rename only with the right.
- An empty or out-of-range slot of `0xB409` answers `0x20C3`, not `0x20C2` / `0x20C1`.
- The premium item stores `rename_resets_relations` with the right and resets no relations yet ([`../../roadmap.md`](../../roadmap.md)).

## Not checked

How the client decides to open the rename window for `0x140F`. The captures show it on selecting a character whose name contains `-`. No capture holds `0xB410` / `0xB413`: their bytes come from the layouts (pdb2016).
