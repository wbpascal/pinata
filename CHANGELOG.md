# Changelog

## 0.3.0 – Items and NPC economy (unreleased)

A character has an inventory: items can be moved, split, stacked, sorted, worn, dropped, picked up and used, and an item with an end time expires. Merchants sell and buy for cen, with a buy-back list and soul stones, and the storage keeper opens the account storage. Every action that changes an item or cen is written to a game log in the database. Maps have no mobs yet, and stats and skills do not work.

### New

- A node with the WorldManager or the Zone part reads the item tables of the data directory at start-up (`ItemInfo.shn` with more columns, `ItemInfoServer.shn`, `BelongTypeInfo.shn`, `UseClassTypeInfo.shn`) and does not start when one is missing or damaged, when an item has no `ItemInfoServer` row, or when `Class`, `Type`, `Equip` or `ItemFunc` of an item holds a value outside the original's set; the error names the file and the row (#181).
- The game log: creating and deleting a character and entering and leaving the world each write a row to the database table `game_log`, in the transaction of the action; `docs/user/operation.md`, "Game log", documents the columns, the event types and example queries. The setting `game_log.enabled` (default `true`) switches it off (#182).
- Creating a character writes one game log row `item_created` per starting item, with its item key, item ID and count (#183).
- A deleted character is kept in the database with its items: the administrator restores it with `mix pinata.character.restore <id>` (release: `Persistence.Release.restore_character(<id>)`), which is refused when its slot or its name is taken. Slot and name are free at once, as before. The server never removes a deleted character; `docs/user/operation.md`, "Deleted characters", gives the `DELETE` statement, which is also how a player's erase request is carried out (#184).
- A character that enters the world has its inventory and its equipment: the client shows the stored items with their counts, upgrades and end times. An item instance whose item is missing from the game data stays in the database and is not shown; a `warning` line gives the count at every map login. The character list leaves a worn item of that kind out too, with one `warning` line per worn item (#185).
- Skipping the tutorial gives the character the weapon of its class (`tables/TutorialCharacterData/DEFAULT_ITEM.csv`), worn at once, as on the original server; the game log gets a row `item_created` (#185).
- GM commands: `&makeitem <InxName> [-l<lot>]` (admin level 100) puts a new item into the first free inventory cell, a full stack unless `-l` names the lot; an unknown name or a full inventory does nothing, as on the original server. `&cleariv` (level 1) destroys every item of the GM's inventory. Each created and each destroyed item gets a game log row (`gm_item_created`, `gm_item_destroyed`) with the GM's account in `actor_account_id` (#186).
- GM commands: `&getmoney <n>` (level 100) adds 1 to 4,294,967,295 cen, with a game log row `gm_cen_added`; `&sethp <n>` and `&setsp <n>` (level 100) set HP and SP between 1 and the maximum (#186).
- Items in the inventory can be moved to an empty slot, exchanged, stacked and split: a stack dropped onto a stack of the same item merges into it or fills it to the item's limit, and onto a full stack the two trade places. A request the original server refuses is refused with its code. Merging, filling and splitting each write a game log row (`item_merged`, `item_lot_moved`, `item_split`) (#188).
- The inventory can be sorted with the client's arrange button: items are ordered by the item groups of `shn/ItemSort.shn`, then grade, level and item ID, part stacks of one item are merged up to the item's limit, and empty slots end up last. A second press within 5 seconds is refused; the client shows "An unidentified error code has occurred.: 12457" for it, as on the original server. Merging and filling write the game log rows `item_merged` and `item_lot_moved` (#189).
- Items can be worn and taken off: the equipment window and the ring fingers work. A two-handed weapon takes the shield off in the same step, a shield takes a worn two-hander off, and a bow takes the sword off; the class, the level (random option 13 lowers the demand), the weapon skin rules and a full inventory refuse with the original server's codes. An item that binds when worn is bound from its first equip, and a refused equip never binds. Players in sight see the change at once, and a player who comes into sight later sees what is worn. Wearing an item changes no stats yet. The game log gets a row `item_moved` for each item that changes between inventory and equipment (#190).
- Items can be dropped: the client asks for confirmation, the item lies on the ground where other players in sight see it, only the dropper may pick it up for the item's `looting` time, and it vanishes after its `Vanish` time; an item that may not be dropped is destroyed after two confirmations. Only whole stacks drop, a worn item cannot be dropped yet, and ground items do not survive a stop of their map. The game log gets the rows `item_dropped`, `item_drop_returned` and `item_destroyed` (#191).
- Items on the ground can be picked up: a click within 125 units puts the item into the first stack of the same item that holds the whole lot, else into the first empty inventory cell; the players in sight see it disappear. A request the original server refuses is refused with its code (not the picker's item yet, too far, another dimension, inventory full, the pick-up limit of a kingdom quest item), and of two players who click at once one gets the item. The game log gets the row `item_picked_up` (#192).
- A node with the Zone part reads `shn/KQItem.shn` at start-up and does not start when it is missing or damaged (#192).
- HP and SP potions work: using one takes one piece of the stack and heals up to the character's maximum; at full HP and SP the client says "The selected item does not have any effect when used.", and a second potion within 3 seconds "Cannot use the item yet." Every other consumable (scrolls, buff potions, mounts, chests and so on) answers "The selected item is not usable." until its version; `docs/user/game-data.md`, "Consumables", lists what works. Each use writes a game log row `item_used`. A node with the Zone part reads `shn/ItemUseEffect.shn` and `shn/ActiveSkill.shn` at start-up and does not start when one is missing or damaged (#193).
- A node with the Zone part reads `shn/ItemServerEquipTypeInfo.shn` at start-up and does not start when it is missing or damaged; a data directory imported for an earlier version already holds it (#190).
- Rename items: using "Name Change (Basic)" or "Name Change (Premium)" in the world gives the character the rename right, the character list then offers the rename, and the rename spends the right. No NPC sells them; `&makeitem` creates them. The premium item resets no relations yet. The game log gets the rows `rename_right_granted` and `character_renamed` (#195).
- NPC menus: a click on an NPC within 1,000 units shows its dialog, and a merchant opens its shop window with the goods of its shop list (`tables/NPCItemList/<MobName>`). A node with the Zone part reads the folder `tables/NPCItemList` at start-up and does not start when it is missing or damaged; a merchant without a shop list (`UrgSwaItemMct` in the original data) and a good that names no item sell nothing and each write a `warning` line at start-up (#196).
- Buying and selling at merchants: every merchant with a shop list (`Merchant` `Item`, `WeaponTitle`, `Weapon`, `Skill`) sells its goods for cen and buys items for `SellPrice` × lot; the lot of one purchase is capped at `MaxLot`, and it goes onto the first stack with room for all of it, else into the first empty cell. Cen is the only currency: of the 4,873 goods of the original shop lists, 664 are priced in something else (513 in items, 143 in fame, 4 in gamble coins, 4 in guild tokens) and are refused, as are 69 goods without a price and 97 goods whose items this version cannot create (furniture, riding and capsule items). Each purchase and sale writes a game log row (`item_bought`, `item_sold`) with the cen change. A purchase the database cannot write changes nothing and writes an `error` line; the player stays connected (#197).
- A node with the Zone part reads `shn/ItemMoney.shn` at start-up and does not start when it is missing or damaged (#197).
- Buy-back: an item sold to a merchant can be bought back for the price it was sold for at every `Item` and `Weapon` merchant. The list holds the last 42 sales of the stay on a map; a stackable item is added to the first stack with room, any other returns into the first empty cell. Each buy-back writes a game log row `item_bought_back` (#198).
- Soul stones can be bought: a click on a soul stone merchant (Healer Julia) opens its window with heal, limit and price of the character's class and level, and a purchase takes the cen and adds the stones, up to the limit; the game log gets a row `soul_stones_bought` (#199).
- Soul stones can be used: an HP or SP soul stone heals up to the maximum the client was told at map entry, with the 7 s cooldown of the original (a use in its last 2 s is carried out when it ends); players in sight see the effect; the game log gets a row `soul_stone_used`. The character's stones and its limits are shown from map entry on (#199).
- A node with the Zone part reads the 27 class level tables `tables/World/Param<Class>Server.csv` at start-up and does not start when one is missing or damaged; a data directory imported for 0.2.0 already holds them (#199).
- The account storage: a click on a storage keeper (`StoreManager`, for example Raina on RouN) opens the storage of the account, 72 cells in four pages and its cen, and every character of the account sees the same storage. Items move between the inventory and the storage by drag and drop, merge, split and trade places as in the inventory; what may enter follows the item's `BelongTypeInfo` row (a character-bound item does not enter, an item that may not be stored stays in the inventory) and is refused with the original's code. The client's deposit and withdraw of cen work and clamp the amount to what the giving side holds and to the room of the receiving side. The storage cen is the new table `account_storages` (one row per world and account, created by the first deposit); the items are rows of `item_instances` with no character. The game log gets the rows `item_moved` (a move between inventory and storage), `storage_cen_deposited` and `storage_cen_withdrawn`; a move or a cen transfer the database cannot write changes nothing, answers the client's failure code and writes an `error` line (#200).
- The game log has the new event type `world_lost`: a stay in the world that ends without a leave save (the map entry failed after the character was loaded, the map process crashed or did not answer the leave, the client never arrived on the new map after a map change) now gets this row with the reason in `details`, so every `world_entered` row has its end except in the cases `docs/user/operation.md`, "Game log", lists (a crashed node, a failed save); `docs/user/operation.md`, "Game log", lists the reasons (#220).

### Fixed

- A map that is alive but does not answer a player's request within 5 s no longer counts as crashed: the connection closes with the new `warning` line `Zone: connection closed: map instance did not answer` and the character is saved on the way out when the map answers within another 5 s; when the unanswered request was the removal of the character during a map change, the connection saves the character itself; before, the line was `map instance lost` and nothing was saved (#219).

### Differences from the original server

- `&getmoney` with an amount below 1 does nothing; the original added up to 4,294,967,295 cen for a negative number (Z11-B31). The client no longer prints "[item] has been obtained." for the last picked item after `&getmoney` (Z11-B32) (#186).
- GM commands have only the English word of the original's command table: the Korean alias words of `&hide`, `&show`, `&linkto` and `&kickout` are unknown commands and answer "Invalid command : <word>". Version 0.2.0 accepted them (#187).
- A GM who changes dimension no longer sees the ground items of the dimension they left (P02-B27) (#191).
- A click on an NPC while a shop window is open is ignored; the original switched to the second NPC without telling the client, and every buy-back was then refused without a message (P02-B31) (#196).
- A sale without an open merchant is answered as a failed sale ("Failed to sell the item."); the original answered with a purchase code that the client ignores (Z04-B1) (#197).
- The buy-back list ends at every map change; the original carried it to the next map (#198).
- An item bought back into an empty cell keeps its item key (a part of a stack gets a new one); the original always created a new key (#198).
- A buy-back refused for the item's level tells the client so ("Please check item purchase level."); the original sent the refusal as a purchase answer that the client ignores (Z04-B2) (#198).
- A soul stone use that waits for the end of the cooldown is checked again when it is carried out: with full HP or SP, or a dead character, nothing happens and no stone is spent; the original spent the stone (Z30-B2) (#199).
- A deposit or withdrawal of cen at the account storage with nothing to move now shows "Not enough money to deposit." / "Not enough money to withdraw."; the original sent a short packet that the client misread (Z04-B8) (#200).

### Moving from the previous version

- One migration creates the table `game_log`. SQLite: nothing to do. PostgreSQL: run `bin/pinata eval "Persistence.Release.migrate()"` before the nodes start. The server never deletes game log rows: a public server schedules the `DELETE` statement of `docs/user/operation.md`, "Game log" (#182).
- One migration creates the table `item_instances`, copies every row of the table `items` into it (each item gets its item key) and drops `items`; nothing is lost. SQLite: nothing to do. PostgreSQL: run `bin/pinata eval "Persistence.Release.migrate()"` before the nodes start (#183).
- One migration adds the column `deleted_at` to the table `characters` and makes its two unique indexes partial. SQLite: nothing to do. PostgreSQL: run `bin/pinata eval "Persistence.Release.migrate()"` before the nodes start. Characters deleted from now on stay in the database until the administrator removes them (`docs/user/operation.md`, "Deleted characters") (#184).
- A node with the WorldManager part reads `tables/TutorialCharacterData/DEFAULT_ITEM.csv` at start-up and does not start without it. The data import writes the file; import the data directory again only if it is missing (`GameData.Release.import_data`, from a source checkout `mix pinata.import_data`) (#185).
- A node with the WorldManager or the Zone part reads `shn/ItemSort.shn` at start-up and does not start when it is missing or damaged. The data import copies the file; import the data directory again only if it is missing (#189).
- A node with the Zone part reads `shn/KQItem.shn` at start-up. The data import copies the file; import the data directory again only if it is missing (#192).
- One migration adds the columns `rename_right` and `rename_resets_relations` to the table `characters`. SQLite: nothing to do. PostgreSQL: run `bin/pinata eval "Persistence.Release.migrate()"` before the nodes start (#195).
- A node with the Zone part reads `shn/ItemMoney.shn` at start-up. The file is one of the client tables that the data import copies; import the data directory again only if it is missing (#197).
- One migration creates the table `account_storages`. SQLite: nothing to do. PostgreSQL: run `bin/pinata eval "Persistence.Release.migrate()"` before the nodes start (#200).

## 0.2.0 – Enter the world (2026-11-27)

A character enters the world: the client loads the map, walks and runs, takes gates and town portals to other maps, sees other players and the standing NPCs, and chats (normal, shout, whisper). Logging out, a lost connection and a second login of the account save the character, and a character can be renamed on the character list. Maps have no mobs yet, and items and skills do not work.

### New

- Selecting a character on the character list hands the client to the Zone node that runs the character's stored map; when that map runs nowhere, the client is told "The Map is under maintenance" and an `info` line names the map. A character that has not started the tutorial is asked first; skipping it enters the world (#107).
- A character that enters the world passes the loading screen and stands on its stored map at its stored position, wearing its equipment. Inventory, skills, quests, titles and the shortcut bar are empty until their milestones (#108).
- Entering the world with the real client no longer hangs at "Connecting to the server": after a character is selected the server sends the shortcut bar, key map and game options, empty until their milestones, so the client uses its built-in keys and options (#132).
- A character never arrives on a blocked cell: at a map login, a gate, a town portal and `&linkto` it is put on the nearest free cell, or on the map's start point when there is none in reach; a character saved on a blocked cell is repaired at its next login (#153).
- Walking, running and stopping: the server checks each move against the map's blocked cells and its own position (200 units), moves the character at walk speed 33 / run speed 127 and shows the movement to the players in sight; a refused move puts the character back (#110).
- Players on a map see each other and the standing NPCs: when they enter the map, when they come into or leave each other's sight, and when one leaves the map. A player in a crowd (29 or more objects within 500 units) gets the players of a smaller radius at entry, as in the original. A map without `MapInfo` row and an NPC without `MobInfo` row are logged with an `info` line at start-up (#109).
- Gates: a click on a Gate NPC within reach asks "Do you want to move to … field?"; "Yes" takes the character to the destination of `LinkTable`, saved first, on the Zone node that runs the target map (#112).
- The town portal request takes the character to the destination of `TownPortal.shn` (level limit `MinLevel`); the town portal window of the NPC itself waits for NPC menus (#112).
- A gate whose target map runs on no Zone node does nothing for the player and writes an `info` line naming the gate, its map and the destination (#112).
- A gate or town portal between two maps with the same machine number in `FieldList` on one Zone node changes the map without a reconnect, as the original does inside one zone (#112).
- Normal chat reaches the players in sight, shout every player of the map. A map can forbid either (`Chat` / `Shout` of `FieldList`); shout needs a level above `ShoutLevel` (5) and waits `ShoutDelay` (2 s) between two shouts. A refused line gets no answer, as in the original (#113).
- Chat spam filter: 3 lines of normal chat or shout within 3 s block the player's chat for 10 s, longer for each repeat (`SpamerPenaltyRule.shn`, `SpamerPenalty.shn`); the client shows the block time (#113).
- Whisper: a line to one character of the world by name, whatever the letter case and wherever the character is; an unknown name or a character at character select answers "Cannot find the recipient." (#114).
- Sitting, emotes and jumping are shown to the players in sight; a player who comes into sight sees a sitting or dancing player in that state until it moves. The combat stance is shown too (#115).
- Leaving the world (back to the character list, quit, lost connection) saves map, position, HP, SP, play minutes and the logout time, and the character can be selected again at once (#111).
- Every character in the world is saved every 10 minutes; a crashed map disconnects its players and loses what happened since their last save; stopping the server saves every player first (#111).
- A second login of an account waits until the first session's character is saved; when that takes more than 5 s the login is refused and an `error` line is written (#111).
- Renaming a character on the character list when the client asks for a new name: the name rules of creation with at most 16 bytes; a name in use is refused. The rename right is always refused until items exist (#117).
- GM commands: a character with an admin level above 0 is a GM and can use `&adminlevel`, `&hide`, `&show`, `&dimension <n>`, `&linkto [<map> [<x> <y>]]` and `&kickout <name>` (with the Korean aliases of the original) in the chat line; a `&` line is never shown as chat, and every command line of a GM is written to the server log at `info` (#116).
- `mix pinata.character.admin_level <character name> <level> [--world <n>]` (release: `Persistence.Release.set_admin_level`) sets the admin level of a character (0 to 255) in the database; a GM sees "From <address>" and its admin level at every map entry (#116).
- A node with the Zone part reads the map and NPC tables of the data directory at start-up (`FieldList`, `ShineNPC`, `LinkTable`, `Common` of `ChrCommon`, `MobInfo.shn`, `TownPortal.shn`, `SpamerPenalty.shn`, `SpamerPenaltyRule.shn`) and does not start when one is missing or damaged. Files of the data directory are found whatever the letter case of their names (#105).
- A node with the Zone part runs one map instance per field map (88 with the original data), places the NPCs of `ShineNPC` and logs how many rows it skipped. It does not start when the `.shbd` file of a field map is missing or damaged; the error names the map (#106).
- In multi-node mode each Zone node reports its own `public_host` and `zone.port` to WorldManager (#106).
- The Client data check: a client whose copy of one of 49 client tables differs from the server's is refused at the map login with "The client has been illegally manipulated…", and a `warning` line names the table and both hashes. A node with the Zone part does not start when one of the 49 files is missing; the error names the file (#107).
- A node with the Zone part also reads `ActionViewInfo.shn` at start-up and does not start when it is damaged (#115).
- `bin/pinata rpc "Pinata.Figures.print()"` prints the two capacity figures (packet handling time, tick duration) as bucket counts with the 50th and 99th percentile, merged over all nodes and per node; `Pinata.Figures.reset()` clears them (#118).
- Traces and metrics can be exported over OpenTelemetry (OTLP): the settings `telemetry.otlp_enabled` (default `false`), `telemetry.otlp_endpoint` and `telemetry.trace_ratio` (default `0.01`). The release includes the OpenTelemetry libraries; with the default nothing is exported and no connection is opened (#118).
- SQLite uses one database connection and lets a request wait up to about 10 s: under a busy CPU, logins, map entries and saves no longer fail with "database is locked" or a dropped request (#119).
- `mix pinata.account.create --count <n> --prefix <prefix>` (release: `Persistence.Release.create_accounts`) creates the accounts `<prefix>0001` to `<prefix><n>` with one password (#119).
- `mix pinata.character.place` (release: `Persistence.Release.place_characters`) sets the stored map and position of characters from `name,map,x,y` lines on standard input (#119).
- A client packet that belongs to the protocol but is not built yet is ignored with a `debug` line; before, it closed the connection. A packet outside the protocol still closes it (#108).

### Differences from the original server

- A whisper whose size does not match its item links is ignored; the original copied past its buffer and any player could stop WorldManager with it (W04-B2) (#114).
- The legacy move packets `0x2003` / `0x2005` are ignored; the original moved the character without any check (Z02-B1) (#110).
- The town portal works only within 1000 units of a town portal NPC; the original accepted the request anywhere, a free teleport for a modified client (#112).
- A client request for the appear packet of an object (`0x1C01`) is answered only when the object is in sight (#109).
- Every command line of a GM is logged, whatever its admin level; the original logged none of a GM with a level above 100 (Z11-B1) (#116).
- A rename onto a name that is in use is refused ("The name cannot be used."); the original renamed anyway and two characters shared the name (P02-B42) (#117).
- Skipping the tutorial enters the world on the character's stored map; the original refused the login after the skip (P02-B33) (#107).
- No exit countdown on the server: the character leaves the world at once (the original kept it for up to 13 s); a character select right after "back to character select" is never refused (#111).
- The town portal answers success only after WorldManager accepted the target map, and "cannot be used now" when the map runs nowhere; the original said success and then did nothing (#112).
- `&kickout` reaches a character on any map and node; the original found only characters of the GM's own zone and answered "<garbled name> is not in game" for the others (Z11-B6) (#116).
- A refused map login carries the real refusal code; the original sent another one (Z01-B1) (#107).
- Objects in different dimensions no longer get an appear and a delete packet on every step (P02-B27) (#109).
- A GM in another dimension (`&dimension`) does not get an appear and a delete of every object near it on each step (P02-B27) (#116).
- `&dimension <n>` updates what the GM and the players around it see at once: the GM's client drops the players and NPCs of the dimension it left and shows those of the new one, and the players of the new dimension see the GM appear. The original left this to its appear-and-delete storm on every step (P02-B27) (#154).
- `&kickout` answers "<name> is banned" with the name; the original sent the text without it (P02-B41) (#116).
- The unused `moveattr` bytes of the move packets `0x2018` / `0x201A` are 0; the original sent leftover memory (Z02-B2) (#110).
- The unused bits of the shout flag are 0; the original sent bits of its own memory (P02-B29) (#113).
- The echo of an empty whisper carries 0 item links; the original sent a byte of its own memory (W04-B4) (#114).
- The refusal of the rename right carries the slot of the request; the original sent a byte of its own memory (P02-B34) (#117).

### Moving from the previous version

- `public_host` must be an IPv4 address in text form on a node with the Zone part (every single-node setup): a node with a host name there does not start (#106).
- One new database migration (play minutes and logout time of a character): PostgreSQL nodes need `bin/pinata eval "Persistence.Release.migrate()"` before the start, SQLite migrates itself (#111).
- One new database migration (the admin level of a character, 0 for every existing character): PostgreSQL nodes need `bin/pinata eval "Persistence.Release.migrate()"` before the start, SQLite migrates itself (#116).
- Three new settings, all optional: `telemetry.otlp_enabled`, `telemetry.otlp_endpoint` and `telemetry.trace_ratio`; with the defaults nothing is exported, so an existing `pinata.toml` needs no change (#118).
- The data directory: one made by the import of 0.1.0 already holds the tables and geometry files that 0.2.0 reads and needs no new import. Import again only a directory that was trimmed or edited by hand and now fails the start-up check (#105).
- A source checkout has the server at the repository root, where every `mix` command now runs (there is no `server/` folder any more), and no longer needs `core.longpaths` on Windows; the original data tables are at `original-data/9Data` (#147).

## 0.1.0 – Login to character select (2026-11-21)

The first version: the unmodified 2016 client logs in, sees the world list, selects a world and lists, creates and deletes its characters; entering the game does not work yet. The server runs as one node with SQLite, on Linux, macOS and Windows, or as one node per part with PostgreSQL. It comes as release archives for four platforms and as a container image, and is set up with one settings file and a data directory imported from an original `9Data` folder.

### New

- Every version is published as release archives for Linux (x86_64, arm64), Windows (x86_64) and macOS (arm64), and as the container image `ghcr.io/wbpascal/pinata` for linux/amd64 and linux/arm64; the Docker Compose example pulls that image (#76).
- The user documentation starts from the release archive and the image; building from source is on its own page, `from-source.md`. The start-up error for a missing data directory names the release command first (#77).
- One settings file, `pinata.toml` (path in `PINATA_CONFIG`), in which every key is optional; a node with a wrong setting prints every problem and does not start. `PINATA_PARTS` chooses the parts a node runs, `DATABASE_URL` overrides `database.url` (#35).
- The data directory: `GameData.Release.import_data` (or `mix pinata.import_data`) makes it from an original `9Data` folder; a node checks it at start-up and does not start on a missing directory or a damaged table (`data.strict_references`) (#43).
- Accounts in SQLite (default `sqlite:./data/pinata.db`, migrated at start-up) or PostgreSQL (migrated with `Persistence.Release.migrate()`; a node does not start while migrations are pending), and commands to create, block and unblock accounts (#38).
- Login: the client version check against `client_version_key`, account login with the client's messages for a wrong password, a blocked and a not login-able account, accounts created at the first login (`login.auto_create_accounts`, on in single-node mode), and the world list. A second login of the same account cuts off the first (#41).
- Selecting a world in the world list takes the client to the world's character list (#42).
- The character list, and the server time the client asks for (#44).
- Character creation, with the original's name rules (1 to 20 bytes, `BadNameFilter`), the level rule for the Sentinel class and the starting values of the data directory (#45).
- Character deletion; the name is free again at once (#46).
- Going back from the character list to the world list, and quitting from the character list (#47).
- Multi-node mode: Login, WorldManager and Zone on separate nodes with PostgreSQL (`cluster.nodes`); a node whose data directory differs from that of the WorldManager node stops. A Docker Compose example runs one container per part (#48).
- SQLite only in single-node mode: a node of a multi-node setup does not start on a `sqlite:` URL. A client packet of the wrong size is dropped instead of closing the connection (#71).
- Windows: single-node mode with SQLite (#72).
- Client connections with the original's framing and cipher, the original's heartbeat (a check after 30 s of silence, close after 180 s more), and limits on the packet rate and on unsent data (`connection.max_packets_per_second`, `connection.max_unsent_bytes`) (#37).
- The server log: listeners, the node start, every connection the server closes and why, login outcomes, cluster events, and a one-line error for a port already in use; `log.level` sets the lowest level printed (#73).

### Differences from the original server

- WorldManager accepts a client only for the account Login selected the world for, and only within 30 s; the original took any account name the client sent and kept the selection forever (W01-B1) (#42).
- A refused character creation sends the code that matches the reason, so the client shows "error in the Max Slot Number" for a wrong or used slot, "wrong class" for the Sentinel level rule and "Failed to create the character." for an invalid name or a database failure; the original reported these as a taken name or with a code the client shows nothing for (W01-B2, D02-B1) (#45).
- An expired token for going back to the world list is always refused; the original could still accept one (L01-B9) (#47).
- A refused world select sends a zeroed key where the original sent 64 bytes of its own memory (P02-B23) (#42).
- The answer to a client of the wrong version sends 0 in a byte the original never wrote (L00-B1) (#41).
- The character list sends zeros where the original sent stale delete information, and both the character list and the answer to a character creation send zeros in two date bits the original left unset (P02-B1, P02-B7) (#44, #45).
