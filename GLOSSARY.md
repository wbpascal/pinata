# Fiesta server rebuild

The language of the new Elixir server that replaces the 2016 Fiesta server binaries while speaking the unchanged client protocol.

## Language

### Deployment

**Part**:
One of the independently startable pieces of the new server: Login, WorldManager or Zone.
_Avoid_: service, component, server (alone)

**Zone node**:
A runtime instance that runs the Zone part and hosts a set of maps with the players on them. A world has one or more.
_Avoid_: zone server, zone (alone), channel

**Single-node mode**:
All parts running inside one runtime instance on one machine. The only mode that may use SQLite.
_Avoid_: offline mode (that is a use of single-node mode, not a synonym), standalone

**Multi-node mode**:
Parts spread over several connected runtime instances. Requires PostgreSQL.
_Avoid_: cluster mode, distributed mode, split mode

**World**:
One game universe with its own characters, behind a shared Login. Several may exist; one is configured for now.
_Avoid_: realm, shard, server

**Server log**:
The lines a node writes about its own operation for the administrator: start-up, connections, failures.
_Avoid_: log (alone), debug output, console output

**Game log**:
The stored record of what players did, kept so an administrator can verify what happened and restore a lost item by hand.
_Avoid_: log (alone), audit log, action log

### Sources of truth

**Original server**:
The 2016 server binaries.
_Avoid_: old server, legacy server

**Reconstruction**:
The behaviour of the original server written down from its binaries: protocol, pseudocode and the bug register. The rebuild is checked against it; a capture outranks it.
_Avoid_: spec (alone), RE docs, analysis

**Original data**:
The data folder the original server shipped with: its client data tables, server data tables and scripts. It is the input of the import task.
_Avoid_: 9Data (alone), source data, data directory (that is the import task's output)

**Client data table**:
An SHN table the unmodified client also holds, kept byte-identical as the source of truth.
_Avoid_: game data, resource file

**Client data check**:
The comparison, at every map entry, of the hashes the client sends for 49 of its client data tables with the server's own; one difference refuses the entry.
_Avoid_: integrity check, checksum check, anti-cheat

**Server data table**:
Game data only the server reads, free to be stored in a new format.
_Avoid_: server-only configuration, TXT config

**Data directory**:
The folder a node reads its client data tables, server data tables, scripts and geometry from, produced by the import task.
_Avoid_: 9Data, resource folder

**Settings**:
The operational values an administrator sets per node: addresses, ports, worlds, database.
_Avoid_: config, server info

### Simulation

**Map instance**:
One running copy of a map with everything on it: players, monsters, NPCs, ground items. A field map has one for the life of its Zone node; instance content (Kingdom Quest, instance dungeon, mini-house) gets one per run.
_Avoid_: map (alone, when the running copy is meant), field, room, channel

**Presence**:
What a Zone connection keeps about its player for one map entry (`Zone.Presence`): the map instance, the object handle, world number, character id, name, admin level and the time of the entry. Everything else is read from the live player on the map instance.
_Avoid_: session (the WorldManager session), player (the struct on the map instance)

**Map table**:
WorldManager's record of which Zone node runs each map instance of its world.
_Avoid_: zone list, map list

**Map change**:
A player leaving one map instance and entering another; the client reconnects.
_Avoid_: link (alone), zone change, teleport

**Reservation**:
What WorldManager holds for a player between leaving a map instance and arriving on the next: the destination, the map-login ticket and the player.
_Avoid_: pending link, link reserve

**Map-login ticket**:
The single-use permission for one character to enter one map instance, issued by WorldManager at character select and at every map change.

**Session**:
An account's connection to a world, from world login until it ends. One account has at most one.
_Avoid_: connection (alone), client, login

**In the world**:
The state of a session whose character is on a map instance or between two. A session on the character list is not in the world.
_Avoid_: in game, online, playing

**Deleted character**:
A character whose player deleted it on the character list. Its row stays with a delete time, it keeps what it owns, the client never sees it, and its slot and name are free. An administrator can restore it until it is purged.
_Avoid_: erased character, soft-deleted character (in user documentation)

**Leave**:
The one way a character stops being in the world, whatever the cause: it is saved and removed from its map instance.
_Avoid_: logout (for the general case), disconnect, exit

**Session loss**:
A session that ends without the client asking for it: connection cut, client killed, part lost.
_Avoid_: disconnect, timeout, drop

**Kick**:
A leave the server forces on a session: by a GM command, a second login of the account, or a failed check.
_Avoid_: ban, cut, kickoff

**Auto-save**:
The save of a character in the world that happens on a fixed period, without any action of the player.
_Avoid_: periodic save, whole save

**Handle**:
The 16-bit number by which the client knows an object on its map. Unique within one map instance; its range tells the object type.
_Avoid_: object id, entity id

**Sight radius**:
The distance, set per map, within which objects of one map instance are told about each other.
_Avoid_: area of interest, view range

**In sight**:
Two objects are in sight of each other when they are within the sight radius and allowed to see each other.

**Dimension**:
A number on every object of a map instance; objects with different numbers are not in sight of each other. Everyone is in dimension 0 unless a GM moves.
_Avoid_: main layer, layer (reserved for the tutorial's separate copy of a map)

**Sub-layer**:
The visibility class of an object, which says one way at a time who may see whom; a hidden GM sees players who do not see the GM.

**Normal chat**:
A chat line that reaches the players in sight of the speaker.
_Avoid_: say, local chat

**Shout**:
A chat line that reaches every player of the speaker's map instance.
_Avoid_: yell, map chat

**Whisper**:
A chat line that reaches one player of the same world, named by the sender, wherever that player is.
_Avoid_: private message, tell

**GM command**:
A normal chat line starting with `&` that the server runs instead of showing it as chat.
_Avoid_: admin command, ampersand command

**Admin level**:
A number from 0 to 255 on a character. A GM command runs when it is at least the command's level; 0 is an ordinary player.
_Avoid_: GM level, rank

**Flow module**:
The module of the Zone part that holds one request of the client on the Zone connection that is more than one packet in and one packet out, from its packet to its answer: the check of the packet, the effect on the map instance, the cluster or the database, and the answer packets and log lines. The packet handler only dispatches to it. Eight exist: the map change (`Zone.Link`), GM commands (`Zone.GmCommand`), NPC menu (`Zone.NpcMenu`), soul stones (`Zone.SoulStone`), merchant trade (`Zone.ShopTrade`), rename items (`Zone.RenameItem`), item use (`Zone.ItemUse`) and item moves (`Zone.ItemMove`); the rule is in `docs/technical/flow-modules.md`.
_Avoid_: handler module, command module, service

**Tick**:
One step of a map instance's time, in which movement, monster behaviour, combat and expiry advance.
_Avoid_: frame, pass, loop

**Bot**:
A player with no connection, driven by the server instead of a client.
_Avoid_: test client (that one talks over the network), NPC, fake player

**Level ceiling**:
The highest level the unmodified client can be told about: 255, for players, monsters and every level requirement alike. Fixed; no data can raise it.
_Avoid_: maximum level, level limit (alone)

**Level cap**:
The highest level a character can reach on a running server. Set by the server data tables, never above the level ceiling.
_Avoid_: maximum level, level ceiling

### Items

**Item**:
A row of the item table of the game data: a kind of thing, named by its item id.
_Avoid_: item type, item template

**Item instance**:
One thing a player has. It keeps its item key from creation to destruction.
_Avoid_: item (alone, for the instance), item object

**Item key**:
The number that names one item instance. It is never given to another instance.
_Avoid_: item serial, registration number

**Box**:
A place with numbered slots that holds stored item instances: inventory, equipment or account storage.
_Avoid_: container, storage (for a box in general), bag

**Account storage**:
The box that all characters of one account in one world share.
_Avoid_: storage (alone), warehouse, bank

**Cen**:
The money of the game. A character has cen, and an account storage has its own.
_Avoid_: money, gold

**Lot**:
How many pieces one item instance holds. An item's `MaxLot` is the most a player's action can put into one instance.
_Avoid_: count, amount, quantity, stack size

**Move**:
An item instance goes to an empty slot, in the same box or another one. Also the client's request that leads to a move, a merge, an exchange or a split-and-merge.
_Avoid_: relocate, relocation, drag

**Exchange**:
Two item instances trade their slots. Each keeps its item key.
_Avoid_: swap, switch

**Merge**:
The whole lot of one item instance goes into another instance of the same item. The first instance is destroyed.
_Avoid_: stack (as a verb), combine

**Split**:
A part of an item instance's lot becomes a new item instance, with a new item key, in an empty slot.
_Avoid_: divide, unstack

**Split-and-merge**:
A part of an item instance's lot goes into another instance of the same item, filling it to `MaxLot`. Both instances stay.
_Avoid_: partial merge, top-up

**Auto-arrange**:
The player's request to have the server sort the inventory.
_Avoid_: auto stack, auto-sort, organize

**Equip**:
An item instance goes from the inventory to its slot in the equipment.
_Avoid_: wear (as the action), put on

**Unequip**:
An item instance goes from the equipment to an empty inventory slot.
_Avoid_: take off, remove

**Bound**:
An item instance that can no longer change its owner. An item's table row says what binds it, for example the first equip.
_Avoid_: soulbound, belonged

**Equipment look**:
What other players see of a character's equipment: the item and upgrade per visible slot.
_Avoid_: appearance, brief (for the data)

**Drop**:
The player's request to put an item instance from a box onto the ground of the map instance.
_Avoid_: throw away, discard

**Ground item**:
An item instance lying on a map instance, an object with its own handle. It is in no box and belongs to no character.
_Avoid_: drop (as the object), dropped item, loot

**Pick up**:
A ground item goes into a player's inventory.
_Avoid_: loot (as the action), take, obtain

**Pick-up right**:
Who may pick up a ground item. It belongs to one player for a time set per item, then to everyone.
_Avoid_: looting, loot right, owner time

**Vanish**:
A ground item is removed because its time on the ground, set per item, is over.
_Avoid_: despawn, expire, erase

**Destroy**:
An item instance is deleted on its owner's request. It is the fate of an item that may not be dropped.
_Avoid_: break, discard, delete (for the player's action)

**Use**:
The player's request to spend one piece of an item instance for its effect. The lot goes down by one; the last piece destroys the instance.
_Avoid_: consume, activate, drink

**Cooldown**:
The time after an action in which the server refuses the same kind of action.
_Avoid_: delay, cool time, recast

**End time**:
The moment after which an item instance may no longer exist. Most instances have none.
_Avoid_: delete time, expiry date, duration

**Expire**:
The server removes an item instance from its box because its end time has passed. No player asked for it. The Zone connection of the character checks once a minute: inventory, equipment and the account storage while it is open. Until that check the instance can still be used and worn.
_Avoid_: vanish (that is a ground item), destroy (that is a request), time out

**KQ item**:
An item a character may hold only on a Kingdom Quest map (`KQItem` in `ItemInfoServer`). The server removes it from inventory and equipment at every map login on any other map; until Kingdom Quests are built that is every map. The account storage is not touched. No player asked for it, and it has no end time.
_Avoid_: quest item, event item, destroy or expire (for its removal)

**Soul stone**:
A healing charge a character buys from an NPC and spends for HP or SP. A character has a number of each kind; they are not item instances and lie in no box.
_Avoid_: stone (alone), potion (for a soul stone)

**Class level table**:
One table per character class with one row per level, `tables/World/Param<Class>Server.csv`. This version reads from it the heal, the stock limit and the price of the soul stones.
_Avoid_: param table, stat table

**Rename right**:
The permission to change a character's name once on the character list. A rename item grants it when used; the rename spends it.
_Avoid_: name change ticket, rename flag

**NPC menu**:
The dialog the client shows after a click on an NPC, before the NPC does anything. The player's choice in it starts the NPC's role.
_Avoid_: server menu (that is the server's yes / no dialog), NPC dialog, shop window

**Open NPC**:
The one NPC a player is dealing with at the moment. It stays open until the player closes its window, walks away or leaves the map.
_Avoid_: current NPC, clicked NPC, trade (that is between two players)

**Merchant**:
An NPC that sells the items of its shop list and buys items from players.
_Avoid_: vendor, shop NPC, trader

**Shop list**:
The items one merchant sells.
_Avoid_: shop table, market, store (that is account storage)

**Storage keeper**:
An NPC that opens the account storage of the player's account. The account storage is open exactly while a storage keeper is the player's open NPC.
_Avoid_: StoreManager (that is the role's name in the original's tables), banker, warehouse NPC

**Deposit**:
To put cen of a character into the account storage. An item is moved into account storage, never deposited.
_Avoid_: store, bank, put in

**Withdraw**:
To take cen out of the account storage onto a character. An item is moved out of account storage, never withdrawn.
_Avoid_: take out, retrieve

**Buy-back list**:
The item instances a player has sold to merchants and may still buy back at the price they were sold for. The list holds 42 entries and the oldest entry leaves when it is full; it ends at a map change, at the logout and with the connection.
_Avoid_: repurchase list, sell list, sold items

### Delivery

**Milestone**:
A slice of the rebuild that is usable with the real client on its own.
_Avoid_: phase, stage

**Milestone map**:
The planning issue of one milestone. It is opened early to collect points for that milestone and charted into tickets when the milestone before closes.

**Capture checkpoint**:
A point where a milestone waits for named packet captures and a manual check with the real client before it may close.
_Avoid_: gate

**Release**:
The self-contained server directory for one operating system and CPU, holding its own runtime. It is the same thing whether downloaded or built from source.
_Avoid_: binary release, build, binaries

**Version**:
A numbered, published state of the server, made when a milestone closes. A milestone is not closed until its version exists.
_Avoid_: release (that is the directory), milestone release

**Release archive**:
The downloadable file that holds the release of one version for one platform.
_Avoid_: binary, download, package

**Changelog**:
The record of what each version changed for an administrator or a player: a title, a short summary of the most important changes, and every change one of them can observe. Internal work is not in it.
_Avoid_: release notes, history

**Original-server bug**:
Behaviour of the original server judged unintended, listed in the bug register. Fixed silently unless the fix changes packets or gameplay.

**User documentation**:
What an administrator needs to run and manage the rebuilt server, one page per task.
_Avoid_: admin guide, manual

**Technical documentation**:
How the rebuilt server is built and how it talks to the client, at the level of parts, processes and flows. It says how things are; the reasons are in the ADRs.
_Avoid_: architecture docs, developer docs

### Testing

**Capture**:
A recording of real traffic between the unmodified client and the original server, with its scenario notes.
_Avoid_: dump, trace, pcap (that is its file format)

**Transcript**:
The decrypted packets of one capture in order, per connection and direction, in a form tests read.
_Avoid_: fixture, decoded capture

**Replay test**:
A test that sends a transcript's client packets to the new server and requires the server packets it answers with to equal the transcript's.
_Avoid_: capture test, golden test

**Test client**:
The stand-in for the game client that tests use to talk to the new server over the network.
_Avoid_: simulated client, fake client, bot (a bot is a player without a connection)

**Mask**:
A named packet field that a replay test does not compare because its value cannot match the capture.
_Avoid_: ignore list, wildcard

**Deferral**:
A packet, packet field, client packet or object (a mob) that a replay test leaves out for now because the milestone that builds it has not landed: a server packet or field is not compared, a client packet is not sent or a built one is sent in its place, an object's packets are taken out, a placeholder packet the original does not send is dropped, or a packet the original does not send is required as the answer of a client packet (the expected difference of a fixed original-server bug). It names that milestone, which removes it.
_Avoid_: mask (a mask never goes away), skip, placeholder (that is what the server sends meanwhile)

**Replay cut**:
The point in a transcript where a replay test ends before the capture does, with its reason: behind it the new server cannot match the capture, by decision or because the capture needs an operator action.
_Avoid_: stop point (that one moves forward as milestones land; a replay cut stays), truncation

**Handle map**:
The pairing a replay test builds between identifiers the original server handed out and the ones the new server hands out, which must stay consistent for the whole replay.

**Load run**:
A manual run in which many test clients play a fixed script against a server to check the capacity targets. It is part of a milestone's capture checkpoint.
_Avoid_: load test (alone), stress test, benchmark

**Capacity figure**:
One of the two measured values a load run passes or fails on: packet handling time and tick duration.
_Avoid_: metric, KPI, latency

**World scenario**:
The load run that spreads the full player count of one world over its maps.
_Avoid_: spread test, world test

**Crowd scenario**:
The load run that puts the full player count of one map instance on a single map instance, spread over the whole map.
_Avoid_: zone test, single-map test

### Security

**Untrusted input**:
Every byte received from a client connection, before and after login, whatever program sent it.
_Avoid_: user input, client data, external input

**Trust boundary**:
The place where untrusted input becomes checked values: the packet handler. Nothing behind it receives a value a client wrote.
_Avoid_: validation layer, sanitiser, firewall

**Impossible input**:
Untrusted input that the unmodified 2016 client cannot produce. The server owes it no compatible behaviour.
_Avoid_: invalid packet, malformed packet (that is one kind of it), hack attempt

**Refused request**:
Input the unmodified client can produce but the server declines at that moment, answered with the error code of the original server.
_Avoid_: error, rejection, failure
