# Flow: GM commands

A `0x2001` chat line that starts with `&` is a GM command (`Zone.Handler`, `Zone.Flow`, `Zone.GmCommand`). The
Zone connection (`Zone.Handler`) hands the line to the GM command flow module `Zone.GmCommand`
([`../flow-modules.md`](../flow-modules.md)): `Zone.GmCommand.packet/2` cuts it, returns its log line as an effect,
parses it and looks the word up in the one command table; `Zone.GmCommand.perform/1` runs `&hide`, `&show`,
`&dimension`, `&sethp` and `&setsp` on the map instance, `&kickout` through the WorldManager session of another
character and `&makeitem`, `&getmoney` and `&cleariv` through `Persistence`, and `Zone.GmCommand.result/2` sends
the answer (and, for the item commands, replaces the item state `Zone.Handler.t().items`). `&linkto` is handed to the map change flow (`Zone.Link.linkto/3`,
[`map-change.md`](map-change.md)). Source: `docs/pseudocode/zone/Z11-gm-commands.md` §1, §3.1, §4.3, §4.4 and §7.4 (`so_ply_AdminCommand` @ FUN_00427a40,
`ListIter_AmpCmdArgument` @ FUN_00427550). User documentation: [`gm-commands.md`](../../user/gm-commands.md).

## The frame

```mermaid
sequenceDiagram
    participant C as GM client
    participant Z as Zone connection (Zone.Handler)
    participant G as Zone.GmCommand
    C->>Z: 0x2001 {item_link_count, "&…", links}
    alt not in the world (before 0x1803)
        Note over Z: ignored, as every chat packet
    else in the world
        Z->>G: packet(state, 0x2001)
        alt admin level 0
            G-->>Z: no effect: no answer, no log line, never shown as chat
        else
            Note over G: cut the line at 100 bytes, parse(line), lookup(word, admin level)
            G-->>Z: info line "GM command: character …: …", then the effects below
            alt unknown word
                Z->>C: 0x2011 {0, "Invalid command : <word>"}
            else known word, level too low
                Note over Z: no answer
            else &adminlevel
                Z->>C: 0x2011 {0, "Admin level is <n>"}
            else other command
                Note over Z: perform/1 of the flow, then result/2 (below)
            end
        end
    end
```

### Checks, in order

1. The connection is in the world (step `:in_world`); before `0x1803` a chat packet is ignored.
2. The line starts with `&`: then none of the chat rules (item-link limit, spam filter, shout) applies.
3. Admin level 0: silence (no answer, no log line).
4. The line is cut at 100 bytes and logged at `info` with `inspect/1` of the name and the line (control bytes of the
   client stay escaped). Z11-B1 fixed: the original logs nothing of a GM with a level above 100.
5. `Zone.GmCommand.parse/1`: tokens split on spaces outside `"` quotes, `\` escapes the next byte, empty tokens
   dropped; the word cut at 20 bytes, at most 12 arguments, each cut at 32 bytes (Z11-B2 fixed: the original copies
   an argument of any length into its 32-byte buffer).
6. `Zone.GmCommand.lookup/2`: exact, case-sensitive word; the level of the table (`&adminlevel`, `&cleariv` 1,
   `&hide`, `&show`, `&linkto`, `&kickout` 10, `&dimension`, `&makeitem`, `&getmoney`, `&sethp`, `&setsp` 100) against the character's admin level. The table holds only the English
   word of each command: the Korean alias words of the original's table are unknown words (rule: module doc of
   `Zone.GmCommand`).

A number argument is read as `sscanf("%d")` (`Zone.GmCommand.number/1`): no digits is 0, clamped to the signed
32-bit range.

The admin level is the column `characters.admin_level`, loaded with the character at the first map login
(`Persistence.load_character/3`, `Zone.Player.new/5`), kept in the player struct across map changes and copied
into the connection's `Zone.Presence` at every map entry. The task
`Persistence.Release.set_admin_level/3` writes only the database.

## `&hide`, `&show`, `&dimension` through the map instance

```mermaid
sequenceDiagram
    participant C as GM client
    participant Z as GM's Zone connection (Zone.GmCommand.perform/1)
    participant M as Zone.MapInstance
    participant O as Other players' connections
    C->>Z: 0x2001 "&hide"
    Z->>M: action(handle, :hide)
    M-)O: 0x1805 {GM handle} (those in sight before)
    M-)Z: 0x242A {288 STA_GMHIDEMODE, 4200000000}
    Note over M: sub-layer 3 (AdminHide)
    Z->>C: 0x242A
    C->>Z: 0x2001 "&show"
    Z->>M: action(handle, :show)
    alt hidden
        Note over M: sub-layer 0
        M-)Z: 0x2428 {GM handle, 288}
        M-)O: 0x2428 {GM handle, 288} (those in sight now)
    else not hidden
        Note over M: nothing
    end
    C->>Z: 0x2001 "&dimension <n>"
    Z->>M: action(handle, {:dimension, n})
    M-)O: 0x1805 {GM handle} (those in sight under the old number, also when n is the same)
    Note over M: dimension n
    M-)Z: 0x1C0E of each object no longer seen, 0x1805 of each ground item no longer seen, then the appears of each object and 0x1C0A of each ground item seen only now
    Z->>C: 0x1C0E, 0x1805, 0x1C06 / 0x1C08, 0x1C0A
    M-)O: appear of the GM (those that see it under n)
```

The actions run like the other actions (`docs/technical/flows/actions.md`): a player in mode 0 is ignored, the
mover is stepped first. After `&show` nothing announces the GM: the other client asks with `0x1C01` when it sees a
move of an object it does not know (`Zone.Sight`, [`../sight.md`](../sight.md)). `&dimension` runs one exchange
(`Zone.Sight.dimension/3`, [`../sight.md`](../sight.md), "Dimension change"), computed from the GM's sight under the
old number and under the new one: `0x1805 {GM handle}` to the players that saw the GM under the old number; to the
GM the `0x1C0E` of every player and NPC it no longer sees, the `0x1805` of every ground item it no longer sees, then
the appear packets of every player and NPC it sees only now and the `0x1C0A` of every ground item it sees only now
(with its own pick-up bit); the GM's appear to every player that sees it under the new number. Players count in mode
1 within the full radius, ground items within the full radius, NPCs are every NPC of the map. While the GM is in
another dimension it gets no re-broadcast of a ground item whose pick-up right ends
([`ground-items.md`](ground-items.md)). The same number again sends `0x1805` and then the GM's appear to the players that
see it, and nothing to the GM. No abstate is stored: the hide icon
is not sent again after a map change or a relog. `Zone.MapInstance.relocate/3` (a `0x1809`) and every entry into a
map instance reset the dimension and the sub-layer to 0 without a packet.

P02-B27 (fixed by decision, issue 90): the original sends an appear and a delete of each object near a GM in another
dimension for every step; the rebuild applies the sight rules once: the dimension exchange runs once per command,
nothing runs per step. The same holds for ground items: a GM who changes dimension no longer sees the ground items of
the dimension it left.

## `&sethp`, `&setsp` through the map instance

```mermaid
sequenceDiagram
    participant C as GM client
    participant Z as GM's Zone connection (Zone.GmCommand.perform/1)
    participant M as Zone.MapInstance
    C->>Z: 0x2001 "&sethp <n>"
    Z->>M: action(handle, {:set_hp, number(n)})
    Note over M: character.hp = max(1, min(n, max_hp)), hp_order + 1
    M-)Z: 0x240E {hp, order}
    Z->>C: 0x240E
    C->>Z: 0x2001 "&setsp <n>"
    Z->>M: action(handle, {:set_sp, number(n)})
    Note over M: character.sp = max(1, min(n, max_sp))
    M-)Z: 0x240F {sp}
    Z->>C: 0x240F
```

Nothing goes to other players and no game log row is written. The maxima are `Zone.Player.max_hp` / `max_sp`: the
HP and SP stored when the character was loaded, kept across map changes and sent in `0x1802` and the flags `0x10` /
`0x11` of `0x1035` (placeholder until milestone 4). Never below 1: there is no death before milestone 4. The order
of `0x240E` counts up from 1 (the entry burst) per player and is reset at every arrival. The saves store the new
values (`Zone.Player.saved/1`). Z11 §4.4 (`ac_Sethp` FUN_0041c9d0, `ac_Setsp` FUN_0041cad0) infers no packet; the
capture of scenario 21 shows `0x240E {1, order}` 20 ms after `&sethp 1` and `0x240F {1}` after `&setsp 1`
(capture-validation §20.3). The capture wins.

## `&makeitem`, `&getmoney`, `&cleariv` through Persistence

The first item flows (rule: [`../flow-modules.md`](../flow-modules.md), "Item flows"). `packet/2` reads the item
state `Zone.Handler.t().items` and builds the request; `perform/1` runs one `Persistence` operation, which writes
the items or the cen and the game log rows in one transaction; `result/2` replaces the item state only after the
operation succeeded.

```mermaid
sequenceDiagram
    participant C as GM client
    participant Z as GM's Zone connection (Zone.GmCommand)
    participant P as Persistence (one transaction)
    C->>Z: 0x2001 "&makeitem <InxName> [-l<n>]" / "&getmoney <n>" / "&cleariv"
    Note over Z: packet/2: name, lot, class, free cell (Zone.Items) / amount 1 .. 2^32-1, room in the purse / instances of box 9
    alt refused
        Note over Z: one debug line, no answer, nothing written
    else &makeitem
        Z->>P: gm_create_item(owner, fresh item in slot s)
        Note over P: insert into the free cell, game log gm_item_created
        P-->>Z: {:ok, stored instance}
        Note over Z: result/2: Zone.Items.put/2
        Z->>C: 0x3001 {9/s, 9/s, item}
    else &getmoney
        Z->>P: gm_add_cen(owner, cen, amount)
        Note over P: money = cen + amount where money = cen, game log gm_cen_added
        P-->>Z: {:ok, new cen}
        Note over Z: result/2: Zone.Items.put_cen/2
        Z->>C: 0x1033 {cen}
    else &cleariv
        Z->>P: gm_clear_inventory(owner, instances)
        Note over P: delete each instance (key, cell, lot) in key order, game log gm_item_destroyed each
        P-->>Z: :ok
        Note over Z: result/2: Zone.Items.delete/3 each
        Z->>C: 0x3001 {9/s, 9/s, 0xFFFF} per instance, in slot order
    end
    alt {:error, :mismatch} or {:error, :database}
        Note over P: rolled back
        Z->>C: connection closed (error line "item operation failed: <command>, character <id>: <reason>")
    end
```

Checks of `packet/2`, in order: `&makeitem` without a name; the name (`Zone.Items.id_of/1`, byte-exact `InxName`,
the last of several rows) and the item (`GameData.item/1`); the lot of `-l` (only for a class with a lot,
`1 .. min(max(MaxLot, 1), wire maximum)`); the class (`Zone.Items.fresh_gm/2`); a free cell among the 48 cells of the
inventory (`Zone.Items.free_slot/1`; an `:unknown` or `:invalid` occupant keeps its cell). `&getmoney`: the amount is
read like `number/1` without the 32-bit clamp, 1 to 4,294,967,295, and is cut to the room left below
`Zone.Items.max_cen/0` (the largest `bigint`); a full purse is refused. `&cleariv`: the `Instance`s of box 9; an
`:unknown` or `:invalid` occupant stays (one `debug` line with the count); an empty inventory touches no database.

A mismatch means the stored state differs from the connection's item state (the row was changed behind its back);
`Persistence` writes no line of its own for it, the connection closes with its `error` line and keeps its item
state. A database failure has the `Persistence: the database failed in gm_…` line before it.

The fresh attribute (`Zone.Items.fresh_gm/2`): the lot classes
the default with the lot; weapons, armour, shields, boots and bracelets the default with `option_flag` 1 (identified,
no options); amulets also the first upgrade option byte 1 (captured: `NormalEar117`); a bind item one empty portal
`{0xFFFF, 10000, 10000}`; an amount item `MaxLot` as amount; skill scrolls, licences, coins and KQ items the
default. Upgrade 0, no end time, no random option roll.

Original-server bugs: Z11-B12 kept (an unknown name or a full inventory answers nothing); Z11-B31 fixed (the
original reads the amount unsigned and adds up to 4,294,967,295 cen for a negative number; here below 1 is refused);
Z11-B32 fixed (the original sends `0x300A` NC_ITEM_PICK_ACK after `0x1033`, so the client repeats "[item] has been
obtained." for the last picked item; the replay of capture 38 defers that packet as `:absent`); Z11-B8 cannot occur
(there is no key list to run out of); Z11-B43 holds (`Zone.Handler` matches `"&" <> _`, so an empty line is chat,
never a command). Not checked against the original: whether `&makeitem` refuses a second bind item; Pinata does not.

## `&linkto` into the map change

```mermaid
sequenceDiagram
    participant C as GM client
    participant Z as Zone connection (Zone.Link.perform/1)
    participant M as Zone.MapInstance
    participant L as Zone.Link.run/4
    C->>Z: 0x2001 "&linkto [<map> [<x> <y>]]"
    Note over Z: Zone.GmCommand.packet/2 returns the effect of Zone.Link.linkto/3
    alt no argument
        Z->>M: free_spot()
        M-->>Z: {x, y} on the own map, or :error (info line, nobody moves)
    else "-"
        Z->>C: 0x2011 {0, "Invalid map name"}
    else <map>
        Note over Z: MapInfo row of the map, else "Invalid map name"
        Note over Z: (x, y) = the two numbers, else RegenX / RegenY; negative: info line, nobody moves
    end
    Z->>L: run(presence, live player, session, dest)
    alt same map instance
        L-->>Z: {:same, …}
        Z->>C: 0x1809 {map index, x, y}
    else other map instance or node
        L-->>Z: {:other, …} or {:moved, …}
        Z->>C: 0x180A or 0x1809 (see map-change.md)
    else map not running (or no MapInfo row)
        Z->>C: 0x2011 {0, "Invalid map name"}
    end
```

`&linkto` takes the path of the gates and the town portal ([`map-change.md`](map-change.md)) with the origin `:gm`:
no answer packet of its own; the refusals other than "not running" and "no `MapInfo` row" log their usual line. The free spot is a random
point of the map whose cell is free, by rejection sampling of at most 100 draws through `Random.uniform/1`
(shortcut: not the quadtree of `bd_FindEmptyCoord` FUN_00438960, Z09 §9.4). Like every arrival, the target point is placed by the map instance: the GM
lands on the nearest free cell of the point, or on the map's start point (`RegenX` / `RegenY`) when there is none in
reach, and `0x1809` carries the placed point; with no free cell around either the change is refused with the
`warning` line `Zone: map change refused: no free cell on <map> around (<x>, <y>)` and no answer.

## `&kickout` across Zone connection, session and Zone connection

```mermaid
sequenceDiagram
    participant C as GM client
    participant Z as GM's Zone connection (Zone.GmCommand.perform/1)
    participant G as Cluster.Sessions (:pg)
    participant S as Kicked session (WorldManager connection, any node)
    participant K as Kicked Zone connection (any node)
    participant X as Kicked client
    C->>Z: 0x2001 "&kickout <name>"
    Z->>G: find_character(world, name)
    alt not found
        Z->>C: 0x2011 {0, "<name> is not in game"}
    else found
        Z-)S: {:cluster, {:kick, 0x068B}}
        Z->>C: 0x2011 {0, "<name> is banned"}
        S->>X: 0x0C17 {0x068B}
        Note over S: info line "kicked", reservation dropped, leaves the character group
        S-)K: {:cluster, :kicked} (when it has a Zone connection)
        K->>K: close "kicked": removed from the map (0x1805 to those in sight), saved
        X->>S: 0x0C18 {0} (the client closes the session)
    end
```

The lookup is by character name, ASCII letter case ignored (the whisper lookup), so it reaches a session on any
WorldManager node and a player between two maps: then the open reservation is dropped and the later `0x1801` of that
player is refused with `0x1804 {0x141}`. The GM's connection does not wait for the kick, so its notice can come
before the `0x1805` of the kicked player (the capture of scenario 52 has the `0x1805` first). The notices name the
character as the GM typed it. P02-B41 fixed: the original sends `" is banned"` without the name. Z11-B6 fixed: the
original found only players of the GM's own zone and answered "<garbled name> is not in game" for the others; here
"is not in game" means the name is not in the world, and it carries the name. A second `&kickout` of the same name
answers "is not in game": the session left the character group.

## Packets

| Opcode | Direction | Fields |
|---|---|---|
| `0x2001` NC_ACT_CHAT_REQ | client → Zone | `item_link_count: u8`, `content` (u8 length), `links` |
| `0x2011` NC_ACT_NOTICE_CMD | Zone → client | `unused: u8` (sent as 0; Z09-B54 kept: the original leaves it unwritten), `text` (u8 length) |
| `0x242A` NC_BAT_ABSTATEINFORM_NOEFFECT_CMD | Zone → GM | `abstate: u32` (288), `keep_time: u32` (ms, 4 200 000 000) |
| `0x2428` NC_BAT_ABSTATERESET_CMD | Zone → GM and players in sight | `handle: u16`, `abstate: u32` (288) |
| `0x1805` NC_MAP_LOGOUT_CMD | Zone → players in sight | `handle: u16` |
| `0x0C17` NC_USER_CONNECTCUT_CMD | WorldManager → kicked client | `error: u16` (`0x068B`) |
| `0x3001` NC_ITEM_CELLCHANGE_CMD | Zone → GM | `exchange: u16`, `location: u16` (both the cell, `9 <<< 10 ||| slot`), `item` (item ID and attribute, or `0xFFFF` for an emptied cell) |
| `0x1033` NC_CHAR_CENCHANGE_CMD | Zone → GM | `cen: u64` (the new cen) |
| `0x240E` NC_BAT_HPCHANGE_CMD | Zone → GM | `hp: u32`, `order: u16` |
| `0x240F` NC_BAT_SPCHANGE_CMD | Zone → GM | `sp: u32` |

## Not built

`AdminLvSet.shn` is not loaded: it changes only the levels of `&scrint`, `&templink` and `&oxblock`; it is loaded
when the first of those is built (issue 93). The mini-house refusals of the original, `&linkto -` to the normal
location (it answers "Invalid map name"), every other command word, the GM chat colour bit, the GM chat ban and the
original's separate `AmpersandCommandLog` file. Of `&makeitem`: the options `-u`, `-s`, `-p`, `-e`, `-n` (ignored),
random option rolls and amulet upgrade steps, the classes furniture, decoration, item chest, house skin, KQ step,
riding, costume weapon and shield, action item, capsule, closed and open card, money and pet
(`{:error, {:class_not_built, class}}`), inventory pages beyond the 48 cells (charged items, milestone 9). Real
maximum HP / SP (milestone 4).
