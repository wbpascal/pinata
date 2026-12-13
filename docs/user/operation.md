# Operation

## Start, stop, logs

From the release (see [`install.md`](install.md)), with the path to its `bin/pinata`:

| Action | Command |
|---|---|
| start in the foreground | `bin/pinata start` |
| start in the background | `bin/pinata daemon` |
| stop | `bin/pinata stop` |
| OS process id | `bin/pinata pid` |
| shell into the running node | `bin/pinata remote` |
| run a command | `bin/pinata eval "<expression>"` |
| run a command on the running node | `bin/pinata rpc "<expression>"` |

A string inside an expression is written `~s(...)`, not in double quotes. On Windows there is no `daemon`: `bin/pinata start` stays in the foreground of its window; stop it with `bin/pinata stop` from another window; that is the recommended way. `Ctrl-C` twice in its window was not tried on Windows. See [`install.md`](install.md), section "Windows", for the other differences.

The settings file defaults to `./pinata.toml` and the data directory to `./data`, both relative to the working directory the command starts in, so start from the directory that holds them or set `PINATA_CONFIG` (path of the settings file) and `data_dir`. `PINATA_PARTS` chooses the parts of the node (see [`multi-node.md`](multi-node.md) and [`settings.md`](settings.md)). To start a node from a source checkout, see [`from-source.md`](from-source.md).

Logs go to standard output; under Docker Compose read them with `docker compose logs`. Start-up failures are printed to standard error. A node logs at start-up the number of game tables and rows it loaded and how long it took. What the server log holds, and how to read it, is in "Server log" below.

## Start-up failures

| Message | Meaning |
|---|---|
| `Invalid settings, the node does not start:` followed by one line per problem | the settings file or an environment variable is wrong; every problem is listed (see [`settings.md`](settings.md)) |
| `Invalid game data, the node does not start:` followed by one line per problem | the data directory is missing or a table is damaged (see [`install.md`](install.md)) |
| `map <name>: BlockInfo/<name>.shbd: file not found` or `map <name>: BlockInfo/<name>.shbd: damaged block data ...` under `Invalid game data` | a node with the Zone part needs the block data file of every field map; import the data directory again |
| `shn/<file>: file not found (needed for the Client data check)` under `Invalid game data` | a node with the Zone part needs the 49 client tables of the Client data check (below); import the data directory again |
| `public_host: a node with the Zone part needs an IPv4 address in text form ...` under `Invalid settings` | `public_host` is a host name; use an IPv4 address such as `203.0.113.7` |
| the database messages in the next section | `database.url` is unusable or migrations are pending |
| `Data directory digest mismatch, the node stops:` | multi-node mode: this node's data directory differs from that of the WorldManager node; the node stops with exit status 1 (see [`multi-node.md`](multi-node.md)) |
| `<Part>: cannot listen on port <port>: address already in use. The node does not start.` (`<Part>` is `Login`, `WorldManager` or `Zone`) | the listener port of that part is already in use, for example by a node that is still running; stop it or change `login.port`, `world_manager.port` or `zone.port`. Other reasons (`permission denied`) use the same form. The OTP reports that follow it are not part of the message |
| no message: the node starts and logs that it listens, but the client cannot connect or its connection hangs | Windows: another program listens on the same port on the loopback address `127.0.0.1`. Windows lets the node listen on `0.0.0.0` on that port without an error, and connections to `127.0.0.1` reach the other program (seen with Logitech G HUB on 9010). Check with `netstat -ano` (look for `127.0.0.1:<port>` in state `LISTENING` and the process id in the last column) and change `login.port`, `world_manager.port` or `zone.port` |

## Server log

Every line is `date time [level] Part: message`, for example

```
2026-11-20 14:03:11.482 [info] Login: listening on 0.0.0.0:9010
```

Timestamps are UTC whatever the machine's time zone. `Part` is `Login`, `WorldManager`, `Zone`, `Pinata`, `Cluster`, `Persistence` or `GameData`. The setting `log.level` (`debug`, `info`, `warning` or `error`, default `info`; see [`settings.md`](settings.md)) is the lowest level that is printed.

| Level | Meaning | Examples |
|---|---|---|
| `error` | the server failed, an administrator must act | database failure, digest mismatch |
| `warning` | the server is degraded or defended itself | limit exceeded, send failed, node lost, world unavailable |
| `info` | normal events worth a line | node started, listening, login accepted or refused, client protocol violations (unknown opcode, wrong first packet, wrong version key) |
| `debug` | per-packet and per-connection detail | dropped wrong-size packet, dropped known but unbuilt packet, connection accepted, close initiated by the client |

A password, a login token, a world key or the database URL is never printed. An account name is printed in double quotes, as it was typed. A peer is the address and port of the client, for example `127.0.0.1:51234`.

Lines an administrator acts on:

| Line | Level | Meaning / what to do |
|---|---|---|
| `<Part>: listening on <address>:<port>` | info | the listener is bound; the address is the one the socket reports |
| `Pinata: node started, parts <parts>, <single-node or multi-node> mode, database <sqlite or postgres>` | info | the node is up; this is the last start-up line |
| `Zone: <n> of <total> NPC rows skipped: their map does not run` | info | the NPC rows of maps that are not field maps are not placed (12 of 537 in the original data) |
| `Zone: merchant <MobName> sells nothing: no shop list in tables/NPCItemList` | warning | at start: a merchant has no shop list, so its shop window does not open (`UrgSwaItemMct` in the original data). Add the list (see [`game-data.md`](game-data.md), "Put an item in a shop") or ignore it |
| `Zone: shop list of <MobName>: no item named <name>, left out` | warning | at start: a shop list names an item that `ItemInfo.shn` does not have; that good is not sold (`ManaBurn13` of `BeraSkillHal` in the original data). Correct the name or ignore it |
| `WorldManager: Zone node <node> joined world <n> at <host>:<port>, <m> maps` | info | a Zone node joined; `<m>` maps are assigned to it |
| `Zone: world <n>: <m> map instances started` | info | the Zone node runs its maps |
| `Zone: world <n>: <m> map instances taken over from a lost Zone node` | info | this Zone node got the maps of a lost one |
| `WorldManager: Zone node <node> of world <n> lost, <a> maps reassigned, <b> not running` | warning | a Zone node is gone; `<b>` maps run nowhere until a Zone node offering them joins |
| `Zone: WorldManager of world <n> lost, joining again when it returns` | warning | the Zone node joins again once a second |
| `Zone: map <name>: block data loaded, <n> bytes` | info | the first player entered the map |
| `Zone: map <name>: no free cell around (<x>, <y>), placed at the regen point` | info | a character arrived on a point without a free cell in reach (for example saved on a blocked cell, or `&linkto` far outside the walkable area) and was put on the map's start point instead |
| `Zone: map <name>: no MapInfo row, sight radius 0` | info | a map instance started for a map that `MapInfo.shn` does not list (`RouCos04` in the 2016 data): players on it see nobody and no NPC. Nothing to do unless you edited the data |
| `Zone: map <name>: NPC <mob name> not shown: no MobInfo row` | info | a `ShineNPC` row names a mob that `MobInfo.shn` does not have (`KDSoccer_MctNPC` on `Eld` in the 2016 data): the NPC is not shown. Nothing to do unless you edited the data |
| `Zone: map login: character <id>: <n> item instances of unknown items not sent, peer <peer>` | warning | stored item instances whose item has no `ItemInfo` / `ItemInfoServer` row in the data directory; they stay in the database and are not shown, and their slots stay occupied. Restore the data directory if it was edited |
| `Zone: map login: character <id>: <n> item instances with unreadable attributes not sent, peer <peer>` | warning | stored item instances whose attributes do not fit the item's class, or whose slot is outside 0..1023; they stay in the database and are not shown, and their slots stay occupied. Report it |
| `Zone: map <name>: <file>: <reason>` | error | the block data of a map could not be read at the first entry; the entry is refused. Restore the file |
| `Zone: map instance <name> of world <n> crashed (<reason>), started again empty` | error | a map process crashed; it runs again with nobody on it. Report the reason |
| `<Part>: connection closed: oversized frame, peer <peer>` | info | the client sent a frame larger than the protocol allows; the server cut it off |
| `<Part>: connection closed: unknown opcode 0x<opcode>, peer <peer>` | info | the client sent a packet the server does not know; it was cut off |
| `<Part>: dropped a known but unbuilt packet 0x<opcode>, peer <peer>` | debug | Zone or WorldManager: the client sent a packet of the protocol this version does not handle yet; it was ignored and the connection goes on |
| `<Part>: connection closed: wrong first packet, peer <peer>` | info | the first packet was not the one the part expects (`0x0C65` at Login, `0x0C0F` at WorldManager) |
| `Login: connection closed: unexpected packet instead of the login, peer <peer>` | info | after the version check the client did not send a login |
| `Login: connection closed: wrong version key, peer <peer>` | info | the client's version key differs from `client_version_key`; the client needs the other build or the setting needs changing |
| `<Part>: connection closed: session replaced, peer <peer>` | info | the same account logged in again; the older connection was cut off |
| `<Part>: connection closed: heartbeat timeout, peer <peer>` | info | the client was silent for 210 s |
| `<Part>: connection closed: packet rate exceeded, peer <peer>` | warning | the client sent more than `connection.max_packets_per_second` packets in one second |
| `<Part>: connection closed: unsent bytes exceeded, peer <peer>` | warning | the client does not read what the server sends (`connection.max_unsent_bytes`) |
| `<Part>: connection closed: send failed, peer <peer>` | warning | a send to the client failed, usually because the client had already gone |
| `WorldManager: connection closed: world login refused, no matching reservation, peer <peer>` | info | the client came to WorldManager with a key Login never gave it, or with an old one |
| `WorldManager: connection closed: character list failed, database failure, peer <peer>` | warning | the database failed; look for the `Persistence` line before it |
| `Login: login accepted, account "<name>", peer <peer>` | info | the login succeeded |
| `Login: login accepted with a login token, account "<name>", peer <peer>` | info | a client came back from WorldManager to the world list |
| `Login: connection closed: login refused, account "<name>", unknown account, peer <peer>` | info | no such account (and `login.auto_create_accounts` is off); the name is as typed |
| `Login: connection closed: login refused, account "<name>", wrong password, peer <peer>` | info | the password did not match |
| `Login: connection closed: login refused, account "<name>", blocked, peer <peer>` | info | the account is blocked |
| `Login: connection closed: login refused, account "<name>", not login-able, peer <peer>` | info | the account may not log in |
| `Login: connection closed: login refused, account "<name>", database failure, peer <peer>` | info | the database failed; look for the `Persistence` line before it. The client is told "unknown account" |
| `Login: connection closed: login refused, unknown or expired login token, peer <peer>` | info | the client used a login token that does not exist, was used or is older than 10 s |
| `GameData: Client data check: 49 tables hashed, <n> ms` | info | a node with the Zone part hashed the client tables at start |
| `WorldManager: character login refused: map <map> is not running, peer <peer>` | info | a character's stored map runs on no Zone node; the client is told "The Map is under maintenance" |
| `WorldManager: character list: character <id>: worn item <item_id> in slot <slot> has no game data row, not shown, peer <peer>` | warning | a worn item of a character has no `ItemInfo` / `ItemInfoServer` row in the data directory; the character list and the look in the world leave it out, and the item stays in the database. Restore the data directory if it was edited (same cause as the `Zone: map login` line above) |
| `WorldManager: tutorial skip: character <id>: item <item_id> not given, box <box> slot <slot> is occupied, peer <peer>` | warning | the character skipped the tutorial but the cell of a tutorial item already holds an item; the item is not given and the skip goes on. `tables/DefaultCharacterData/ITEM.csv` and `tables/TutorialCharacterData/DEFAULT_ITEM.csv` both give the class an item for the same cell: change one of them |
| `WorldManager: tutorial skip refused: character <id>: a tutorial item of class <class> is unknown or a weapon for no hand, peer <peer>` | warning | a row of the class in `tables/TutorialCharacterData/DEFAULT_ITEM.csv` names an item `ItemInfo.shn` does not have, or a weapon whose `Equip` is not a hand (10 or 12); the skip is refused with an error code and the character stays at the tutorial question. Fix the row |
| `WorldManager: character login failed, database failure, peer <peer>` / `WorldManager: tutorial skip failed, database failure, peer <peer>` | warning | the database failed; look for the `Persistence` line before it |
| `Zone: connection closed: Client data check failed: character "<name>", table <table>, server <hash>, client "<hash>", peer <peer>` | warning | the client's copy of a table differs from the server's (see "Client data check" below) |
| `Zone: map login accepted: character <id>, map <map>, peer <peer>` | info | the client entered the Zone node |
| `Zone: chat dropped: <n> item links, peer <peer>` | info | a line of normal chat with more than 76 item links was dropped (the unmodified client does not send it) |
| `Zone: shout dropped: <n> item links, peer <peer>` | info | a shout with more than 76 item links was dropped |
| `Zone: emote ignored: unknown id <id>, peer <peer>` / `Zone: emote ignored: charged emote <id>, peer <peer>` | info | an emote with no `ActionViewInfo` row, or a charged emote sent as a plain one, was ignored (the unmodified client does not send it) |
| `Zone: emote stop ignored: unknown id <id>, peer <peer>` | info | an emote stop with no `ActionViewInfo` row was ignored |
| `Zone: stance ignored: mode <mode>, peer <peer>` | info | a stance change other than 1 (normal) or 2 (combat) was ignored |
| `Zone: shout off: ShoutLevel or ShoutDelay missing in ChrCommon` | info | at start: the data directory lacks a shout value, so nobody can shout (see "Chat" below) |
| `Zone: chat spam filter off: no usable row in SpamerPenaltyRule or SpamerPenalty` | info | at start: the spam filter tables are empty or unusable, so chat is not limited (see "Chat" below) |
| `Zone: connection closed: map login refused: <reason>, peer <peer>` | info | `no session for the handle`, `no map-login ticket`, `reserved for another Zone node` or `not the reserved character`: the client came to the Zone without a fresh character login |
| `Zone: connection closed: map entry failed: <reason>, peer <peer>` | warning | the character could not be placed on its map after the map login (`database failure`, `character not found`, `no map instance`, `a game data row is missing`, `block data unreadable`, `map instance full`, `no free cell`: no free cell around the saved position nor the map's start point); the client is told `0x142`. For a database failure or unreadable block data look for the `Persistence` or `Zone: map` line before it |
| `Zone: connection closed: map login complete failed: not on the map, peer <peer>` | warning | the client reported the map loaded for a player the map does not hold; report it |
| `Zone: connection closed: session ended, peer <peer>` | info | the WorldManager connection of the player ended, so the Zone connection was closed (the character is saved) |
| `Zone: left the world: character <id>, map <map>, peer <peer>` | info | a character left the world and was saved |
| `Zone: auto-save failed: character <id>, <reason>, peer <peer>` | error | the 10-minute save failed (`character not found`, `database failure`, `not on the map`); the character stays in the world. For a database failure look for the `Persistence` line before it |
| `Zone: save at leave failed: character <id>, <reason>, peer <peer>` | error | the save when the character left failed (`character not found`, `database failure`, `map instance lost`: the map process crashed at that moment, see the `crashed` line; `map instance did not answer`: the map process is alive but did not answer in 5 s, there is no `crashed` line); what happened since the last save is lost. For `map instance lost` and `map instance did not answer` the game log gets a `world_lost` row. For a database failure look for the `Persistence` line before it |
| `Zone: map change: character <id>, map <from> to <to>, peer <peer>` | info | a character went through a gate or the town portal to another map; it was saved and the client reconnects to the Zone node of the target map, or (both maps on this Zone node with the same machine number, `FieldList` column `Fiesta`) loads the new map on the same connection |
| `Zone: gate <npc> on map <map>: destination <target> is not running, peer <peer>` | info | a player answered "Yes" at a gate whose target map runs on no Zone node; nothing happens for the player (`EventF` in the 2016 data has no `FieldList` row and never runs) |
| `Zone: town portal refused: map <map> is not running, peer <peer>` | info | the town portal's target map runs on no Zone node; the client is told it cannot be used now |
| `Zone: gate <npc> on map <map>: no LinkTable row for <argument>, peer <peer>` | info | a Gate NPC has no usable `LinkTable` row; the click does nothing. Nothing to do unless you edited the data |
| `Zone: gate <npc> on map <map>: no MapInfo row for <client map>, peer <peer>` | info | a gate leads to a map that `MapInfo.shn` does not list; the click does nothing. Nothing to do unless you edited the data |
| `Zone: map change refused: no MapInfo row for <client map>, peer <peer>` | info | a town portal row leads to a map that `MapInfo.shn` does not list; refused. Nothing to do unless you edited the data |
| `Zone: map change refused: no free cell on <map> around (<x>, <y>), peer <peer>` | warning | neither the target point of a map change nor the map's start point has a free cell in reach; the character stays where it is. Check the block data and the `MapInfo` start point of the map |
| `Zone: map change refused: save failed: character <id>, <reason>, peer <peer>` | error | the save before a map change failed (`character not found`, `database failure`); the character stays on its map. For a database failure look for the `Persistence` line before it |
| `Zone: map change failed: not on the map, peer <peer>` | warning | the character was no longer on its map instance when the map change ran; report it |
| `Zone: connection closed: map change failed: no session, peer <peer>` | warning | the WorldManager connection ended, or the player went back to character select, during a map change; the character was saved at its old position |
| `WorldManager: map-login ticket dropped: back to the character list, peer <peer>` | info | the player went back to character select between two maps (or before entering a map); nothing to do |
| `Zone: NPC click dropped: role <role> <argument> is not built, peer <peer>` | debug | a click on an NPC whose role (storage, guild, other gate kinds) this version does not handle |
| `Zone: NPC click dropped: NPC <MobName> is open, peer <peer>` | debug | a click on an NPC while a shop window is open; ignored until the player closes it or walks away |
| `Zone: merchant <MobName> on map <map> has no shop list, peer <peer>` | debug | a click on a merchant without a shop list (see the `warning` line at start) |
| `Zone: NPC menu answer dropped: no NPC menu is open, peer <peer>` / `Zone: NPC menu answer dropped: too far from where the menu opened, peer <peer>` | debug | an answer to the NPC menu without a menu, or after the player walked more than 1000 units away |
| `Zone: open NPC closed: out of range, peer <peer>` | debug | the player walked more than 1000 units away from an open shop |
| `Zone: soul stone merchant <MobName>: no level row for class <class> level <level>, peer <peer>` / `Zone: soul stone merchant <MobName>: not on the map, peer <peer>` | debug | a click on a soul stone merchant for a character whose class and level have no row in `tables/World/Param<Class>Server.csv`; no window opens. Nothing to do unless you edited the data |
| `Zone: soul stone purchase ignored: number 0, peer <peer>` | info | a soul stone purchase of 0 stones was ignored (the unmodified client does not send it) |
| `Zone: soul stone purchase refused: <reason>, peer <peer>` | debug | a soul stone purchase was refused (`no soul stone merchant is open`, `no level row`, `over the limit of <n>`, `<price> cen needed`); the client shows the message |
| `Zone: soul stone purchase failed: character <id>, database failure, peer <peer>` | error | the database failed during a soul stone purchase; nothing was bought and the client is told the purchase failed, the player stays connected. Look for the `Persistence` line before it |
| `Zone: connection closed: soul stone purchase failed: character <id>, the stored cen or soul stones differ, peer <peer>` | error | the database holds other cen or soul stones for the character than the Zone node; the client is disconnected and nothing was bought. Something else wrote the row (a manual `UPDATE` while the character was in the world); report it otherwise |
| `Zone: soul stone use refused: <reason>, peer <peer>` | debug | a soul stone use was refused (`not on the map`, `the map forbids soul stones`, `the map forbids items`, `dead`, `HP is full`, `SP is full`, `no level row`); the client is told |
| `Zone: soul stone use dropped: <reason>, peer <peer>` / `Zone: soul stone use queued: <HP or SP>, <ms> ms, peer <peer>` / `Zone: queued soul stone use dropped: <reason>, peer <peer>` | debug | a soul stone use without a stone, in the cooldown or already queued was dropped; a use in the last 2 s of the cooldown waits for its end and is checked again then |
| `Zone: connection closed: soul stone use failed: character <id>, <reason>, peer <peer>` | error | the use of a soul stone could not be written (`database failure`: look for the `Persistence` line before it; `the stored soul stones differ`: something else wrote the row); the client is disconnected and no stone was spent |
| `Zone: purchase refused (0x<code>): <reason>, peer <peer>` / `Zone: sale refused (0x<code>): <reason>, peer <peer>` | debug | a purchase or sale at a merchant was refused (no open merchant in range, not on the list, not sold for cen, too expensive, inventory full, not sellable, …); the player got the refusal. Nothing to do |
| `Zone: purchase failed: character <id>, item <item>, database failure, peer <peer>` | error | the database could not write a purchase: nothing changed, the player stays connected and sees nothing. Look for the `Persistence:` line before it |
| `Zone: connection closed: purchase failed: character <id>, item <item>, the item state differs from the database, peer <peer>` | error | the stored cen or inventory of the character differs from what its connection holds; the purchase was not made and the client is disconnected. Report it |
| `Zone: connection closed: sale failed: character <id>, item <item>, <reason>, peer <peer>` | error | a sale could not be written (`database failure`, or `the item state differs from the database`); nothing changed and the client is disconnected. For a database failure look for the `Persistence:` line before it; report the second |
| `Zone: buy-back refused (0x<code>): <reason>, peer <peer>` | debug | a buy-back was refused (wrong mode, no open merchant, an open NPC without a buy-back list, out of range, no entry, level, not enough cen, inventory full); the player got the refusal and the entry stays. Nothing to do |
| `Zone: connection closed: buy-back failed: character <id>, item <item>, <reason>, peer <peer>` | error | a buy-back could not be written (`database failure`, or `the item state differs from the database`); nothing changed and the client is disconnected. For a database failure look for the `Persistence:` line before it; report the second |
| `Zone: connection closed: item expiry failed: character <id>, <reason>, peer <peer>` | error | the once-a-minute removal of expired items could not be written (`database failure`: look for the `Persistence` line before it; `the stored items differ from the item state`: something else changed the rows of the character while it was in the world); the client is disconnected and nothing was removed |
| `Zone: connection closed: KQ item removal failed: character <id>, <reason>, peer <peer>` | error | the removal of the kingdom quest items at a map login could not be written (the same two reasons as for the item expiry); the client is disconnected and nothing was removed |
| `Zone: items expired: character <id>, <n> item instances, peer <peer>` / `Zone: KQ items removed: character <id>, <n> item instances, peer <peer>` | debug | the check removed `<n>` instances |
| `Zone: server menu answer dropped: too far from where the menu opened, peer <peer>` | debug | "Yes" at a gate menu after the player walked more than 1000 units away |
| `Zone: item drop refused: character <id>: a worn item cannot be dropped yet, peer <peer>` | debug | the player tried to drop a worn item; this version drops only items of the inventory |
| `Zone: item menu answer dropped: the cell changed, peer <peer>` / `… too far from where the menu opened, peer <peer>` / `… not on the map, peer <peer>` | debug | OK at a drop or destroy menu after the item moved, after the player walked more than 1000 units away, or after the player left the map; treated as Cancel |
| `Zone: item drop refused: character <id>, map <map>: no free spot, peer <peer>` / `Zone: item drop refused: character <id>: not on the map, peer <peer>` | debug | the map found no free spot around the player, or no longer held the player; the item is back in its cell (`item_drop_returned`) |
| `Zone: item drop refused: character <id>, map <map>: no free ground item handle, peer <peer>` | warning | 3000 items lie on the ground of the map (the limit per map); the item is back in its cell (`item_drop_returned`). The items vanish after their `Vanish` time; nothing to do unless it repeats |
| `Zone: connection closed: item drop failed: character <id>, item key <key>: the stored item differs, peer <peer>` / `… database failure, peer <peer>` | error | the database row of the item does not match what the connection holds, or the database failed; nothing was dropped. For a database failure look for the `Persistence` line before it |
| `Zone: connection closed: item drop failed: character <id>, item key <key>: not put back: <reason>, peer <peer>` | error | the map refused the dropped item and the row could not be written back: the item is lost; its `item_dropped` row names it (`item_key`, `item_id`, `count`, box and slot). Give it back by hand if needed |
| `Zone: connection closed: item destroy failed: character <id>, item key <key>: <reason>, peer <peer>` | error | as `item drop failed`, for a destroy; nothing was destroyed |
| `Zone: item pick-up refused (0x<code>): character <id>: <reason>, peer <peer>` | debug | a pick-up (`0x3009`) was refused and answered with its code; the item stays on the ground. The reasons: `not on the map` (`0x342`), `no such ground item` (`0x34B`, also the loser of two players who click at once), `another dimension or not a ground item` (`0x343`), `farther than 125 units` (`0x344`), `no pick-up right` (`0x345`), `over the pick-up limit of the item` (`0x34A`), `inventory full` (`0x346`). Nothing to do |
| `Zone: connection closed: item pick-up failed: character <id>, item key <key>: <reason>, peer <peer>` | error | the item left the ground but could not be stored: `the stored item differs` (the cell or the key was taken in the database) or `database failure` (look for the `Persistence` line before it). The item is lost; its `item_dropped` row names it. Give it back by hand if needed |
| `Zone: account storage not opened: account <id>, database failure, peer <peer>` | error | the database could not be read when a player opened the account storage: nothing is shown and the storage stays closed. Look for the `Persistence:` line before it |
| `Zone: account storage: account <id>: <n> item instances of unknown items not sent, peer <peer>` / `… with unreadable attributes not sent, peer <peer>` | warning | the account storage holds instances whose item is not in the game data or whose attributes do not fit the item; they stay in the database and are not shown. Once per opening |
| `Zone: storage deposit failed: character <id>, database failure, peer <peer>` / `Zone: storage withdrawal failed: character <id>, database failure, peer <peer>` | error | the database could not write a deposit or withdrawal of cen: nothing changed, the client is told it failed and the player stays connected. Look for the `Persistence:` line before it |
| `Zone: connection closed: storage deposit failed: character <id>, the stored cen differs from the item state, peer <peer>` / `… storage withdrawal failed: …` | error | the stored cen of the character or of the account storage differs from what the connection holds; nothing changed and the client is disconnected. Something else wrote the rows; report it if nothing did |
| `Zone: storage deposit refused (0x<code>): <reason>, peer <peer>` / `Zone: storage withdrawal refused (0x<code>): <reason>, peer <peer>` | debug | a deposit or withdrawal was refused (`the account storage is not open`, `out of range`, `nothing to move`); the client got the refusal code (only `0xF83` shows a message). Nothing to do |
| `Zone: item move failed: character <id>, database failure, peer <peer>` | error | the database could not write a move between the inventory and the account storage: nothing changed, the client is told it failed and the player stays connected. A failed move inside the inventory closes the connection (`Zone: connection closed: item move failed: …`) |
| `Zone: connection closed: map instance lost, peer <peer>` | warning | the map process of the player crashed (see the `crashed` line), noticed when it ended or when a request of the player found it dead; the client is disconnected, nothing is saved; the game log gets a `world_lost` row. A potion or soul stone whose use was written just before stays spent without its heal (the game log row `item_used` or `soul_stone_used` of the character is the last one before this line). |
| `Zone: connection closed: map instance did not answer, peer <peer>` | warning | the map process of the player is alive but did not answer a request of the player within 5 s (overloaded or stuck; there is no `crashed` line). The client is disconnected. The connection asks the map once more to remove the character: when the map answers within another 5 s the character is saved (`left the world` follows), otherwise `save at leave failed: ..., map instance did not answer` follows and what happened since the last save is lost. During a map change the unanswered request can be the removal of the character from the old map: then the connection saves the character itself from what it read just before the change, `left the world` (or `save at leave failed: ..., character not found` / `database failure`) stands before this line, and the map is not asked again. Check the tick duration (`Pinata.Figures.print()`). A potion or soul stone whose use was written just before stays spent; its heal happens when the map answers again while the character is still on it. |
| `Zone: connection closed: map instance stopped, peer <peer>` | info | the map was stopped in order; the character was saved first |
| `<Part>: connection closed: listener stopped, peer <peer>` | info | the part is stopping; on a Zone node the character is saved first |
| `Zone: connection closed: item operation failed: <command>, character <id>: <reason>, peer <peer>` | error | a GM command that changes items or cen (`&makeitem`, `&getmoney`, `&cleariv`) failed and changed nothing: `item state differs from the database` (the stored items or cen of the character were changed by something else while it was in the world) or `database failure` (look for the `Persistence` line before it). The GM's client is disconnected |
| `Login: connection closed: login refused, account "<name>", the old session did not end in time, peer <peer>` / `WorldManager: connection closed: world login refused, the old session did not end in time, peer <peer>` | error | a second login of the account waited 5 s for the first session to end and save, in vain; the client is told the login failed. Look for a stuck Zone node or a slow database |
| `Persistence: world_lost not written: character <id> not found` | error | a stay in the world ended without a save and its `world_lost` game log row could not be written: the character row is gone (deleted from outside the server). The stay has no end row; see "Game log" |
| `WorldManager: the Zone connection did not confirm the leave within 5 s, peer <peer>` | error | "back to character select" did not get the save answer of the Zone node in time; the character cannot enter the world until the Zone connection ends. Look for a stuck Zone node or a slow database. With a map process that does not answer, this line and `Zone: save at leave failed: ..., map instance did not answer` both wait 5 s and either can come first: if the Zone line comes first the character can enter again at once, otherwise only when the Zone connection ends; in both cases nothing was saved (known, not changed in this version) |
| `Cluster: node <node> connected` | info | multi-node mode: another node joined |
| `Cluster: node <node> lost` | warning | multi-node mode: a node went away |
| `Login: world <number> (<name>) is available` | info | multi-node mode: the WorldManager of the world is reachable from Login |
| `Login: world <number> (<name>) is unavailable` | warning | multi-node mode: the world was available and is not any more |
| `Pinata: OpenTelemetry export on, trace ratio <ratio>` | info | `telemetry.otlp_enabled` is true; traces and metrics go to the OTLP endpoint (see "OpenTelemetry" below) |
| `Pinata: OpenTelemetry did not start (<reason>), nothing is exported` | warning | the OpenTelemetry libraries failed to start; the node runs on without export. Report the reason |

The four cluster lines appear in multi-node mode only. Login looks the worlds up once a second; a world is reported unavailable only after it was available, so a Login node that starts before the WorldManager node logs nothing until the world appears. A close by the client is logged at `debug` only.

With export on, the OpenTelemetry libraries write lines of their own without a part, for example `OTLP exporter successfully initialized`, and a line for a failed export when the Collector is unreachable.

## When a character is saved

The Zone node saves a character's map, position, HP and SP:

- at every leave: back to character select, quit, a lost connection, a second login of the account (the leave also adds the play time and the logout time);
- every 10 minutes while the character is in the world;
- when the server stops in order (a node stop, a map stopped in order): every player is saved first, then disconnected.

A crashed map process disconnects its players without a save: what happened since their last save (at most 10 minutes) is lost. A map process that is alive but does not answer a player within 5 s disconnects that player too; the character is saved on the way out if the map answers within another 5 s; when the unanswered request was the removal of the character during a map change, the connection saves the character itself and the map is not asked again. A second login of an account waits until the first session has ended and its character is saved, 5 s at most; after that it is refused with an `error` line (see "Server log").

## Game log

The game log records the actions that change stored state, one row per action, in the database table `game_log` (see `GLOSSARY.md`). Each row is written in the same database transaction as its action: an action that failed has no row, and an action whose row cannot be written fails as on any database failure (an `error` line `Persistence: the database failed in …`). The setting `game_log.enabled` (see [`settings.md`](settings.md)) switches the writing off; rows already written stay. There is no viewer: read the table with SQL, on SQLite with `sqlite3 data/pinata.db`, on PostgreSQL with `psql`.

The table layout is a documented interface: a change to it gets a changelog line.

| Column | Type | What |
|---|---|---|
| `id` | integer | the row number, rising in the order the rows were written |
| `logged_at` | date and time | the time of the action, UTC, in whole seconds; on SQLite text of the form `2026-12-07T19:29:22Z` |
| `type` | text | the event type (table below) |
| `account_id` | integer | the account that acted |
| `character_id` | integer | the character that acted |
| `actor_account_id` | integer | the account of the GM whose command caused the event |
| `map` | text | the map of the action |
| `item_key` | integer | the key of the item instance (`item_instances.id`); a key is never issued twice |
| `item_id` | integer | the item type |
| `count` | integer | the number of items |
| `cen_delta` | integer | the change of the character's money |
| `cen_after` | integer | the character's money after the action |
| `other_character_id` | integer | the other character of a trade or a gift (not written yet) |
| `details` | JSON | what else belongs to the event; `jsonb` on PostgreSQL, JSON text on SQLite |

A column that does not apply to an event type is null. Two indexes serve the usual questions: `(character_id, id)` and `(item_key, id)`. The table has no foreign keys: the rows of a deleted character stay, also after it is purged (see "Deleted characters").

| Type | Written when | Columns |
|---|---|---|
| `character_created` | a character is created | `account_id`, `character_id`, `details` `{"slot": n}` |
| `character_deleted` | a character is deleted | `account_id`, `character_id` (the deleted id), `details` `{"slot": n}` |
| `world_entered` | a character enters the world from character select | `account_id`, `character_id`, `map` (the stored map it enters) |
| `world_left` | a character leaves the world: back to character select, quit, a lost connection, a second login, a stop of the server | `account_id`, `character_id`, `map` (the saved map), `details` `{"play_minutes": n}` |
| `world_lost` | a stay in the world ends without a leave save: see the reasons below | `account_id`, `character_id`, `map` (the map of the character's last save, where it enters next), `details` `{"reason": r}` |
| `item_created` | a character is created: one row per starting item; a character skips the tutorial: one row per tutorial item given | `account_id`, `character_id`, `item_key`, `item_id`, `count`, `details` `{"box": b, "slot": s}` |
| `item_dropped` | a player drops an item: it leaves the database and lies on the ground of the map | `account_id`, `character_id`, `map`, `item_key`, `item_id`, `count`, `details` `{"box": b, "slot": s}` (the cell it left) |
| `item_drop_returned` | the map refused the dropped item (no free spot, too many items on the ground): the item is back in its cell under the same key | the columns of `item_dropped` |
| `item_picked_up` | a player picks up a ground item: into an empty cell the row is back under the same item key, onto a stack the picked key ends | the columns of `item_dropped` (`item_key` the kept or the ended key, `count` the picked lot); `details` `{"box": 9, "slot": s}` (the new cell), or `{"into_key": k, "box": 9, "slot": s, "lot_after": n}` onto a stack |
| `item_destroyed` | a player destroys an item that may not be dropped | the columns of `item_dropped` |

A move inside one box (inventory or storage) writes no row; a move between the inventory and the storage writes `item_moved`, and merging, filling and splitting write their own rows (`item_merged`, `item_lot_moved`, `item_split`) whichever boxes they join. A ground item that vanishes (after the item's `Vanish` time) leaves no row of its own: its `item_dropped` row is the last one of its item key; a picked-up item has an `item_picked_up` row after its `item_dropped` row. Later versions add types (money, trades). Never logged: chat, map changes, emotes and refused requests; refusals are in the server log. A `world_entered` row has no `world_left` row when the entry fails after the character was loaded, when the map process or the node crashes, and when the client never arrives on the new map after a map change to another node. A `world_left` row can carry `play_minutes` 0: when the removal of the character from its map got no answer during a map change to another connection (`map instance did not answer`), the save before the removal already added the minutes.
| `soul_stones_bought` | a character buys HP or SP soul stones | `account_id`, `character_id`, `count` (the stones bought), `cen_delta` (minus the price), `cen_after`, `details` `{"kind": "hp" or "sp", "stones_after": n}` |
| `soul_stone_used` | a character uses an HP or SP soul stone | `account_id`, `character_id`, `count` 1, `details` `{"kind": "hp" or "sp", "stones_after": n}` |
| `item_bought` | a character buys from a merchant | `account_id`, `character_id`, `map`, `item_key`, `item_id`, `count` (the lot bought), `cen_delta` (negative), `cen_after`, `details` `{"box": 9, "slot": s, "lot_after": n, "merchant": "<MobName>"}` |
| `item_sold` | a character sells to a merchant | `account_id`, `character_id`, `map`, `item_key` (the sold instance), `item_id`, `count` (the lot sold), `cen_delta` (positive), `cen_after`, `details` `{"box": 9, "slot": s, "lot_left": n, "merchant": "<MobName>"}` |
| `item_bought_back` | a character buys a sold item back | `account_id`, `character_id`, `map`, `item_key` (the created or grown instance), `item_id`, `count` (the lot), `cen_delta` (negative), `cen_after`, `details` `{"box": 9, "slot": s, "lot_after": n, "merchant": "<MobName>", "sold_key": k}` (`sold_key`: the key the item had when it was sold; equal to `item_key` when the item returned under it) |
| `rename_right_granted` | a character uses a rename item and gets the rename right | `account_id`, `character_id`, `item_key`, `item_id`, `count` 1, `details` `{"box": 9, "slot": s, "lot_after": n, "resets_relations": true or false}` |
| `character_renamed` | a character is renamed by its rename right on the character list | `account_id`, `character_id`, `details` `{"slot": n, "old_name": hex, "new_name": hex, "resets_relations": true or false}`; the names as hex text of their bytes |
| `item_used` | a character uses an item (a potion), one row per use | `account_id`, `character_id`, `map`, `item_key`, `item_id`, `count` 1, `details` `{"lot_after": n}` (the lot left in the cell, 0 when the last piece was used) |
| `item_moved` | a character moves an item between its inventory and the account storage; an exchange of two items between the two boxes writes two rows | `account_id`, `character_id`, `item_key`, `item_id`, `count` (the lot), `details` `{"from_box": b, "from_slot": s, "box": b, "slot": s}` (box 9 is the inventory, box 6 the account storage) |
| `storage_cen_deposited` | a character deposits cen into the account storage | `account_id`, `character_id`, `cen_delta` (minus the amount), `cen_after` (the character's cen), `details` `{"storage_cen_after": n}` |
| `storage_cen_withdrawn` | a character withdraws cen from the account storage | `account_id`, `character_id`, `cen_delta` (the amount), `cen_after`, `details` `{"storage_cen_after": n}` |

| `gm_item_created` | a GM made an item with `&makeitem` | `account_id`, `character_id` (the GM's), `actor_account_id` (the GM's account), `item_key`, `item_id`, `count` (the lot), `details` `{"box": 9, "slot": s}` |
| `gm_cen_added` | a GM added cen with `&getmoney` | `account_id`, `character_id`, `actor_account_id`, `cen_delta`, `cen_after` |
| `gm_item_destroyed` | a GM emptied its inventory with `&cleariv`: one row per destroyed item | `account_id`, `character_id`, `actor_account_id`, `item_key`, `item_id`, `count` (the lot), `details` `{"box": 9, "slot": s}` |
| `item_expired` | a character in the world holds an item whose end time has passed and the once-a-minute check removed it (inventory, equipment, or the open account storage): one row per instance | `account_id`, `character_id` (the character whose connection ran the check, also for the account storage), `item_key`, `item_id`, `count` (the lot), `details` `{"box": b, "slot": s, "expires_at": "<UTC time>"}` |
| `kq_item_removed` | a character entered a map (`0x1803`) holding a kingdom quest item (`KQItem` 1 in `shn/ItemInfoServer.shn`) in the inventory or the equipment and the server removed it: one row per instance | `account_id`, `character_id`, `item_key`, `item_id`, `count` (the lot), `details` `{"box": b, "slot": s}` |

| `item_merged` | a player drops a stack onto a stack of the same item in the inventory and the two become one | `account_id`, `character_id`, `item_key` (the stack that is gone), `item_id`, `count` (its lot), `details` `{"into_key": k}` (the stack that holds it now) |
| `item_lot_moved` | a player drops a stack onto a stack of the same item that cannot take it all, and part of it fills the other up to the item's limit | `account_id`, `character_id`, `item_key` (the stack it came from), `item_id`, `count` (the moved lot), `details` `{"into_key": k}` |
| `item_split` | a player splits a stack in the inventory | `account_id`, `character_id`, `item_key` (the new stack), `item_id`, `count` (its lot), `details` `{"from_key": k, "box": b, "slot": s}` |
| `item_moved` | a player wears or takes off an item: one row per item that changes between the inventory and the equipment (an equip into an empty slot one row, a replaced piece two, a two-handed weapon that takes weapon and shield off three) | `account_id`, `character_id`, `item_key`, `item_id`, `count` (the lot), `details` `{"from_box": b, "from_slot": s, "to_box": b, "to_slot": s}` (box 9 is the inventory, box 8 the equipment); becoming bound writes no row |

A move to an empty cell or an exchange of two cells inside the inventory writes no row: the item keys stay the same. A player who sorts the inventory (the arrange button) writes the same rows for each merge (`item_merged`) and each fill (`item_lot_moved`) of the sort, all in the transaction of the sort; the sort itself has no row.

Later versions add other types. Never logged: chat, map changes, emotes and refused requests; refusals are in the server log. Every `world_entered` row is followed by one `world_left` or one `world_lost` row of the same character, except when the node stops without a shutdown (a crash, a kill, a power loss; between two maps: the node of the WorldManager), when the save of the leave fails (`Zone: save at leave failed: character <id>, character not found` or `database failure`), or when the `world_lost` row cannot be written (`Persistence: world_lost not written: character <id> not found`, or the line `Persistence: the database failed in record_world_lost`). For these the next `world_entered` row of the character ends the stay. Between two maps the `world_lost` row is written when the session ends or drops the ticket, not when the old map was left. A `world_left` row can carry `play_minutes` 0: when the removal of the character from its map got no answer during a map change to another connection (`map instance did not answer`), the save before the removal already added the minutes.

The reasons of a `world_lost` row:

| Reason | The stay ended because |
|---|---|
| `entry_failed` | the map entry failed after the character was loaded (no free cell, the map is not running, the map process crashed or did not answer), also the entry on the new map after a map change |
| `map_lost` | the map process of the character crashed (see the `crashed` line) |
| `map_timeout` | the map process did not answer the leave within 5 s |
| `not_on_map` | the leave found the character no longer on its map |
| `no_session` | a map change saved the character and took it off the old map, then its WorldManager session was gone |
| `ticket_dropped` | the client did not arrive on the new map after a map change, and the session ended, went back to character select, logged in a character again or was kicked |
Example queries. Everything of one character:

```sql
SELECT id, logged_at, type, map, details FROM game_log WHERE character_id = 42 ORDER BY id
```

Everything that happened to one item:

```sql
SELECT id, logged_at, type, character_id, count, details FROM game_log WHERE item_key = 1234 ORDER BY id
```

Everything a GM's commands caused:

```sql
SELECT id, logged_at, type, character_id, item_id, count, cen_delta FROM game_log WHERE actor_account_id = 7 ORDER BY id
```

Everything of one day (UTC):

```sql
SELECT id, logged_at, type, character_id FROM game_log WHERE logged_at >= '2026-12-01T00:00:00Z' AND logged_at < '2026-12-02T00:00:00Z' ORDER BY id
```

### Growth and deleting old rows

Estimated growth (assumed, not measured: about 250 bytes per row with indexes; one event per active player every 5 s once combat exists).

| Server | Rows per day | Per month | Per year |
|---|---|---|---|
| Solo offline, 1 player, 2 h a day | 1,400 | 11 MB | 130 MB |
| 30 players online on average | 520,000 | 4 GB | 47 GB |
| 100 players online around the clock | 1,700,000 | 13 GB | 155 GB |

The load run replaces the estimate with a measured figure once the handlers exist. This version writes far fewer rows: two per stay in the world (`world_entered`, then `world_left` or `world_lost`) and one per character created or deleted.

The server never deletes rows and has no retention setting. Delete the rows older than a date with:

```sql
DELETE FROM game_log WHERE logged_at < '2026-06-01T00:00:00Z'
```

A public server must schedule this statement (for example a daily cron job); otherwise the table grows until the disk is full. On SQLite the file does not shrink after a delete; the freed space is reused.

## Client data check

Always on, with no setting. On `0x1801` the client sends a checksum of each of 49 of its tables (`ItemInfo.shn`, `MapViewInfo.shn`, ...; the list is in the technical documentation, `flows/enter-world.md`). A node with the Zone part hashes its own copies at start. A client whose copy of one of them differs is refused and sees "The client has been illegally manipulated…"; the server writes one `warning` line with the table and both hashes. So a changed table must be shipped to the clients, and the Zone nodes must be started again, since they hash the tables only at start.

## Chat

Normal chat reaches the players in sight of the speaker, a shout every player of the map. The values come from the data directory, there is no setting:

- `Chat` and `Shout` of each map in `FieldList` (1 = allowed; a map with 0 forbids it, for example `Shout` on `EldPri`);
- `ShoutLevel` (5: a character must be above it to shout) and `ShoutDelay` (2 seconds between two shouts) in `Common` of `ChrCommon`;
- `SpamerPenaltyRule.shn` (3 lines within 3000 ms) and `SpamerPenalty.shn` (the block and probation time per penalty level, 2016: 10 s / 15 s, 20 s / 30 s, 30 s / 45 s, 60 s / 90 s, up to 3600 s / 5400 s).

A refused line gets no answer, as in the original server. A player who sends too many lines is blocked and sees the client's block message with the seconds left; a repeat offence during the probation time blocks longer. The block is forgotten when the player changes the map or logs in again. A changed table takes effect after a restart of the Zone nodes.

## Capacity figures

A node counts two capacity figures, always, from its start (the counts start at 0 at every node start):

- **packet handling time**: from a decoded client packet to its answers handed to the socket, every packet of every part;
- **tick duration**: the work of one 100 ms tick of a map instance.

`bin/pinata rpc "Pinata.Figures.print()"` prints them:

```
Packet handling time (ms)
  buckets <=: 0.1 0.25 0.5 1 2.5 5 10 25 50 75 100 250 500 1000 +Inf
  all nodes: count 1200, p50 <= 0.25, p99 <= 5, buckets 700 300 150 40 8 2 0 0 0 0 0 0 0 0 0
  pinata@host: count 1200, p50 <= 0.25, p99 <= 5, buckets 700 300 150 40 8 2 0 0 0 0 0 0 0 0 0
Tick duration (ms)
  buckets <=: 0.1 0.25 0.5 1 2.5 5 10 25 50 75 100 250 500 1000 +Inf
  all nodes: count 24, p50 <= 0.1, p99 <= 0.1, buckets 24 0 0 0 0 0 0 0 0 0 0 0 0 0 0
  pinata@host: count 24, p50 <= 0.1, p99 <= 0.1, buckets 24 0 0 0 0 0 0 0 0 0 0 0 0 0 0
```

Each figure is a histogram: `buckets <=` are the upper bounds of the buckets in milliseconds (a duration equal to a bound counts in that bucket; `+Inf` is everything above 1000 ms), `buckets` the counts in the same order. `p50` and `p99` are the bucket bounds that 50 % and 99 % of the counts do not exceed: "p99 <= 50" means at least 99 % of the packets took at most 50 ms; `-` means nothing was counted yet, `> 1000` that the percentile lies in the last bucket. The targets are packet handling time p99 <= 50 ms and tick duration p99 <= 100 ms. In multi-node mode the command asks every connected node: `all nodes` is the sum, then one line per node (`no answer` when a node did not answer within 5 s). `bin/pinata rpc "Pinata.Figures.reset()"` sets the counts of every connected node to 0.

## OpenTelemetry

The node can export traces and metrics over OTLP (HTTP) to an OpenTelemetry Collector or a compatible backend. It is off by default: then nothing is exported and no connection is opened, whatever the `OTEL_*` environment variables say. Three settings control it (see [`settings.md`](settings.md)):

```toml
[telemetry]
otlp_enabled = true
otlp_endpoint = "http://collector:4318"
trace_ratio = 0.01
```

What is exported:

- the spans `pinata.packet` (attributes `part`, `opcode`) and `pinata.tick` (attributes `world`, `map`), a share `telemetry.trace_ratio` of them (default 1 %);
- the histograms `pinata.packet.duration` (attribute `part`) and `pinata.tick.duration`, in milliseconds with the bucket bounds of the capacity figures, every packet and tick counted, sent every 60 s.

The server log is not exported. The metrics part of the OpenTelemetry library for Erlang is experimental. The standard `OTEL_*` variables are described in [`settings.md`](settings.md), section "OpenTelemetry variables".

## Memory

Measured on 2026-11-22: the single-node release (all three parts, SQLite, 2016 `9Data` data directory, no settings file, so OpenTelemetry export off; the release includes the OpenTelemetry libraries) on macOS 27.2.1, Apple M1 Pro (arm64), Erlang/OTP 29, Elixir 1.20.5. Idle, no client connected, about one minute after `bin/pinata daemon`, the 88 map processes running and no block data loaded:

| Measure | Value | Command |
|---|---|---|
| resident set size of the OS process | 195360 kB (191 MB) | `ps -o rss= -p $(bin/pinata pid)` |
| memory the Erlang VM reports | 128152735 bytes (122 MB) | `bin/pinata rpc 'IO.inspect(:erlang.memory(:total))'` |

The game data is held in memory, so the size follows the data directory. A node with the Zone part runs one process per field map (88); the block data of a map is read at its first player and never unloaded. The same node with the block data of all 88 field maps loaded (a stub player entered with `Zone.MapInstance.enter/2` and removed with `leave/2` on every map), after about one minute more:

| Measure | Value | Command |
|---|---|---|
| resident set size of the OS process | 292848 kB (286 MB) | `ps -o rss= -p $(bin/pinata pid)` |
| memory the Erlang VM reports | 219610335 bytes (209 MB) | `bin/pinata rpc 'IO.inspect(:erlang.memory(:total))'` |

The load command was `bin/pinata rpc 'for %{map_id_client: m} <- GameData.plain_field_maps() do {:ok, p} = Zone.MapInstance.whereis(0, m); pl = %Zone.Player{character: %{}, world_no: 0, map: m, x: 0, y: 0, walk_speed: 0, run_speed: 0, map_type: 0, equipment: %{}, address: nil, last_good: {0, 0}}; with {:ok, %Zone.Player{handle: h}} <- Zone.MapInstance.enter(p, pl), do: Zone.MapInstance.leave(p, h) end'`. The stub is placed on the nearest free cell of (0, 0), else of the map's regen point; the block data is read even when both fail (`{:error, :no_free_cell}`). The budget is 512 MB.

On Windows the two commands are `(Get-Process -Id (bin\pinata pid)).WorkingSet64` (PowerShell, bytes) and `bin\pinata rpc "IO.inspect(:erlang.memory(:total))"`.

## Time zone

The in-game clock and the stored dates shown to the client (for example the Kingdom Quest date in the character list) use the time zone of the node's operating system. Set the `TZ` environment variable to change it. On Windows change the time zone of Windows instead: of the `TZ` values only `UTC` has an effect there.

## Character creation

A character name has 1 to 20 bytes, no space, and must pass `shn/BadNameFilter.shn` of the data directory. The Sentinel class needs a character of the level in the row `ChrLevel_CanCreateSen` of `shn/SingleData.shn` on the same account and world. The starting values (map, position, level, items, skills, shortcuts) come from `tables/DefaultCharacterData/*.csv` of the data directory. A change to these files needs a restart.

A rename on the character list follows the same rules with at most 16 bytes, and a name already used in the world is refused whatever the letter case. The rename by the rename right is described under "Rename items".

A database created by an earlier build must be deleted: the initial migration gained columns and tables.

## Account storage

A click on a storage keeper (`StoreManager`, for example Raina on RouN) opens the account storage of the player's account. Its cen is the row of the table `account_storages` (one row per world and account, created by the first deposit; no row means 0 cen); its items are rows of `item_instances` with box 6 and no `character_id`, 72 cells. Every character of the account sees the same storage. The storage is in the database only: change it with the game stopped for the account, or the connection that has it open refuses the next move with a closed connection (`the stored items differ`). The storage cen of an account:

```sql
SELECT world_id, account_id, cen FROM account_storages WHERE account_id = 7
```

The game log rows of the storage are `item_moved`, `storage_cen_deposited` and `storage_cen_withdrawn` ("Game log"); the log lines are in "Server log". Deleting an account removes its storage with it.

## Items the server removes

Two cases remove an item without a player's request. An item with an end time expires: once a minute the server
checks the items of every character in the world, in the inventory, in the equipment and in the account storage while
the character has it open, and removes those whose end time has passed (compared by the minute). The first check
comes 60 seconds after the map has loaded. The item disappears without a message and a worn piece comes off for the
players in sight; until the check it can still be used and worn, as on the original server. An item in a closed
account storage or of a character that is not in the world stays until its next check. Kingdom quest items
(`KQItem` 1 in `shn/ItemInfoServer.shn`, for example the `Q_HpPotion` potions) are removed from the inventory and the
equipment at every map login, because every map counts as a map that is not a kingdom quest map until Kingdom Quests
are built; the account storage is not touched. Both write a game log row per item (`item_expired`,
`kq_item_removed`, see "Game log").

## Rename items

"Name Change (Basic)" (`F_ChangeName`, item 30175) gives the character the rename right when the player uses it in the world; one item is taken. The client then offers the rename on the character list at the next visit, and the rename spends the right. A character holds at most one right: a second rename item is refused ("Already used the Name change- premium item.") and stays in the inventory. "Name Change (Premium)" (`F_ChangeRelation`, item 30176) does the same and is meant to reset the character's relations as well; this version has no relations, so it only gives the right. No NPC sells either item: the GM command `&makeitem` is their source. The game log gets `rename_right_granted` for the use and `character_renamed` for the rename.

## Deleted characters

A character deleted on the character list keeps its row in the table `characters`: the column `deleted_at` holds the time of the delete (UTC). It keeps its items, skills and shortcuts. The client never sees it, and its slot and its name are free at once. The game log gets one row `character_deleted`.

Find the id of a deleted character:

```sql
SELECT id, world_id, account_id, slot, name, deleted_at FROM characters WHERE deleted_at IS NOT NULL ORDER BY deleted_at
```

`name` is stored as bytes: PostgreSQL prints it as hex, `encode(name, 'escape')` shows the text. The `character_id` of a `character_deleted` game log row is the same id.

### Restoring a character

| From the release | From source |
|---|---|
| `bin/pinata eval "Persistence.Release.restore_character(<id>)"` | `mix pinata.character.restore <id>` |

The command may run while the node runs. An account that is at character select sees the character after its next login. It ends with `Character <id> restored: slot <s> of account <a> in world <w>. An account at character select sees it after its next login.` or exits non-zero with one of these messages, and then nothing changed:

| Message | Meaning |
|---|---|
| `The character id must be a whole number above 0.` | the id is not a whole number above 0 |
| `No character with the id <id>.` | no character has this id (it was never created, or it was purged) |
| `Character <id> is not deleted.` | the character is not deleted |
| `Character <id> is not restored: its slot is taken by another character of the account.` | the account has created another character in the slot since the delete |
| `Character <id> is not restored: its name is taken by another character of the world.` | another character of the world has the name, whatever the letter case |
| `The database failed; see the log line above.` | the database could not be reached or queried |
| `Usage: mix pinata.character.restore <character id>` | the arguments are not one whole number |

For a taken slot or name: the player deletes or renames the other character first, then run the restore again.

### Removing deleted characters

The server never removes a deleted character and has no setting for it. Remove the characters deleted before a time with:

```sql
DELETE FROM characters WHERE deleted_at < '2026-06-01T00:00:00Z'
```

It removes them with their items, skills and shortcuts. Live characters have no `deleted_at` and are never matched. After it a restore of these characters is impossible. The game log rows stay (they hold numbers, no names). With the `sqlite3` command-line tool run `PRAGMA foreign_keys = ON;` first in the same session: without it the items, skills and shortcuts of the removed characters stay behind.

A player's request to erase one character is carried out with a statement of the same kind, for that character only: the player deletes the character in the client (or it is already deleted), you find its id with the query at the top of this section, then run (with the same `PRAGMA` first in `sqlite3`):

```sql
DELETE FROM characters WHERE id = <id> AND deleted_at IS NOT NULL
```

It removes that character with its items, skills and shortcuts; the account's other characters, deleted or not, stay.

Accounts have no delete operation.

## Database and migrations

`database.url` (or the environment variable `DATABASE_URL`) has two forms:

- `sqlite:<path>`: the default is `sqlite:./data/pinata.db`. The file and its directory are created and migrated at every start. Nothing to do.
- `postgres://user:password@host/database`: the node refuses to start while migrations are pending. Run them once before you start the nodes of a new version:
  `bin/pinata eval "Persistence.Release.migrate()"` (from a source checkout `mix pinata.migrate`, see [`from-source.md`](from-source.md)).

On Windows a SQLite path may use either slash: `sqlite:C:/pinata/data/pinata.db` or `sqlite:C:\pinata\data\pinata.db` (in the settings file, backslashes need a TOML literal string in single quotes).

Start-up errors from the database:

| Message | Meaning |
|---|---|
| `database.url: unknown scheme: "...", expected sqlite:<path> or postgres://user:password@host/database` | the URL form is not one of the two |
| `database.url: unknown scheme: a URL without scheme, expected ...` | the URL has no `scheme:` part at all (for example a bare file path) |
| `database.url: cannot create the directory of <path> (...)` | the directory of the SQLite file cannot be created |
| `database.url: SQLite works only in single-node mode ...` | the node runs only some parts or has `cluster.nodes` set, and the URL is `sqlite:` (also the default); set a `postgres://` URL (see [`multi-node.md`](multi-node.md)) |
| `The database has N pending migration(s): ...` | PostgreSQL only; run the migrate command named in the message |

## Moving to a new version

1. Stop the node (every node, in multi-node mode).
2. Unpack the release archive of the new version beside the old release (see [`install.md`](install.md)). It makes its own directory `pinata-<version>`, so the old release stays as it is.
3. Keep `pinata.toml` and the data directory where they are; the new release reads them as the old one did.
4. Run the migrations. SQLite: nothing to do, the node migrates the database at start-up. PostgreSQL: `pinata-<version>/bin/pinata eval "Persistence.Release.migrate()"` with the new release, once, before the nodes start.
5. Start the node with the new release: `pinata-<version>/bin/pinata start`.

A database of any version reaches every later one, so a version may be skipped. The changelog section of each version (`CHANGELOG.md` at the repository root, and the text of the release on the releases page) says under "Moving from the previous version" what else is needed, for example importing the data directory again; when you skip versions, read that heading of every version you skip.

With the container image, the new version is a new image tag; for the Docker Compose example see [`multi-node.md`](multi-node.md).
