# GM commands

A GM (game master) is a character with an admin level above 0. A GM types a command into the normal chat line: a
line that starts with `&` is a command and is never shown as chat. New characters have admin level 0 and can use no
command.

## Setting the admin level

The admin level is a number from 0 to 255, stored per character. Set it with the command below. It changes only the
database: a character that is in the world keeps its old level until its next login (a map change does not reload
it).

| From the release | From source |
|---|---|
| `bin/pinata eval "Persistence.Release.set_admin_level(~s(<character name>), <level>)"` | `mix pinata.character.admin_level <character name> <level>` |
| with a world: `bin/pinata eval "Persistence.Release.set_admin_level(~s(<character name>), <level>, <world>)"` | `mix pinata.character.admin_level <character name> <level> --world <world>` |
| Compose: `docker compose exec login /app/bin/pinata eval 'Persistence.Release.set_admin_level(~s(<character name>), <level>)'` | |

The name is compared without regard to ASCII letter case. The world is a world number of the settings
(`[[world]] number`, see [`settings.md`](settings.md)); it may be left out only when exactly one world is configured.
The command uses the same settings file and `DATABASE_URL` as the node and may run while the node runs (see
[`accounts.md`](accounts.md), "Commands"). It ends with
`Admin level of <name> in world <n> set to <level>. Only the database was changed: a character in the world keeps its old level until its next login.`
or exits non-zero with one of these messages:

| Message | Meaning |
|---|---|
| `The level must be 0 to 255.` | the level is out of range |
| `More than one world is configured (<numbers>): name the world with --world <n>.` | no world given, but several are configured |
| `World <n> is not configured.` | the world number is not in the settings |
| `No character named <name> in world <n>.` | no such character in that world |
| `The database failed; see the log line above.` | the database could not be reached or queried |
| `Usage: mix pinata.character.admin_level <character name> <level> [--world <n>]` | wrong arguments of the `mix` task |

A GM sees "From <address>" (the address it connected from) and its admin level in the client at every map entry.

## The commands

| Command | Lowest level | What it does |
|---|---|---|
| `&adminlevel` | 1 | answers "Admin level is <n>" |
| `&hide` | 10 | the GM disappears for every other player (they see the GM leave); the GM gets the hide icon |
| `&show` | 10 | the GM is visible again; the GM and the players in sight see the hide state end. A GM that is not hidden gets no answer |
| `&dimension <n>` | 100 | moves the GM into dimension `n`: players in another dimension see the GM leave, the GM's own view changes at once and the players of the new dimension see the GM appear. Dimension -1 sees everyone and is seen by everyone |
| `&linkto` | 10 | moves the GM to a random free spot of its own map |
| `&linkto <map>` | 10 | moves the GM to the start point of the map (`RegenX`, `RegenY` of `MapInfo`), or the nearest free cell of it |
| `&linkto <map> <x> <y>` | 10 | moves the GM to the nearest free cell of that point of the map, or to the map's start point when there is none in reach |
| `&kickout <name>` | 10 | disconnects the named character from the world, on any node; its position is saved |
| `&makeitem <InxName> [-l<lot>]` | 100 | puts one new item into the first free cell of the GM's inventory (48 cells). `<InxName>` is the `InxName` of `ItemInfo`, with exact case. Without `-l` a stackable item is a full stack (`MaxLot`); `-l<n>` (or `-L<n>`) asks for `n`, from 1 to `MaxLot` |
| `&getmoney <n>` | 100 | adds `n` cen to the GM's character, `n` from 1 to 4,294,967,295. A character holds at most 9,223,372,036,854,775,807 cen: more is cut to that |
| `&cleariv` | 1 | destroys every item of the GM's inventory. Worn equipment stays, and so do items the client is not shown (items without game data, unreadable items) |
| `&sethp <n>` | 100 | sets the GM's HP to `n`, at least 1 and at most the maximum. Without a number: 1 |
| `&setsp <n>` | 100 | sets the GM's SP to `n`, at least 1 and at most the maximum. Without a number: 1 |

Only these English words are commands. The Korean command words of the original server are not built: a GM who
types one gets `Invalid command : <word>`.

A player who comes back into view after `&show` appears only when the other client asks for it (when one of the
two moves); the server sends no appear of its own. A map change ends the hide and sets the
dimension back to 0; the hide icon is not shown again after it.

Answers:

| Answer | When |
|---|---|
| `Invalid command : <word>` | the word is not a command (only a GM gets it) |
| `Invalid map name` | `&linkto` with a map that does not exist, a map that is not running, or `-` |
| `<name> is banned` | `&kickout` found the character and disconnected it |
| `<name> is not in game` | `&kickout` found no character of that name in the world |

A player with admin level 0 gets no answer for any `&` line. A GM whose level is below the command's level gets no
answer either. `&linkto` with a negative coordinate moves nobody and writes the `info` line
`Zone: &linkto ignored: coordinates out of range`; no free spot found writes `Zone: &linkto ignored: no free spot found`. Every `&linkto` lands on a free cell: on the
nearest one of the point, else on the map's start point (the `info` line
`Zone: map <map>: no free cell around (<x>, <y>), placed at the regen point`); with no free cell around either, the
GM stays where it is and the `warning` line `Zone: map change refused: no free cell on <map> around (<x>, <y>)` is
written.

## Item and money commands

`&makeitem`, `&getmoney` and `&cleariv` change the GM's own character only. A refused command answers nothing in
the client; the server writes one `debug` line with the reason:

| Line | When |
|---|---|
| `Zone: &makeitem ignored: no item name` | `&makeitem` without a name |
| `Zone: &makeitem ignored: no item named "<name>"` | no `ItemInfo` row with that `InxName`, or the item has no `ItemInfoServer` row |
| `Zone: &makeitem ignored: lot <n> of <name> out of range 1..<max>` | `-l` with a lot below 1 or above `MaxLot` (`-l` without a number is 0) |
| `Zone: &makeitem ignored: <name>: items of class <class> are not built yet` | the item's class cannot be made yet (see below) |
| `Zone: &makeitem ignored: inventory full` | all 48 inventory cells are taken |
| `Zone: &getmoney ignored: amount out of range` | no number, a number below 1 or above 4,294,967,295 |
| `Zone: &getmoney ignored: the purse is full` | the character already holds the maximum cen |
| `Zone: &cleariv: <n> item instances not shown to the client stay` | `&cleariv` left items the client is not shown |

Every line has `, peer <address>:<port>` at its end. The level `debug` is written only with `log.level = "debug"`
(see [`settings.md`](settings.md)).

`&makeitem` makes the item as a freshly bought one: weapons, armour, shields, boots, bracelets and amulets without
random options, upgrade 0 and no end time. Of the options of the original only `-l` is read; `-u`, `-s`, `-p`, `-e`
and `-n` are ignored. When several items have the same `InxName`, the last row of `ItemInfo` is made. Items of these
classes cannot be made yet, because they need data of later versions: furniture, decorations, item chests, house
skins, KQ steps, mounts, costume weapons and shields, action items, capsules, cards, money items and pets.

Every item made, every `&getmoney` and every item destroyed by `&cleariv` writes a game log row (types
`gm_item_created`, `gm_cen_added`, `gm_item_destroyed`, see [`operation.md`](operation.md), "Game log") with the
GM's account in `actor_account_id`. When the stored items or cen of the GM's character differ from what its
connection holds, or the database fails, nothing is changed and the GM's connection is closed with the `error` line
`Zone: connection closed: item operation failed: <command>, character <id>: <reason>` (`item state differs from the
database` or `database failure`).

`&sethp` and `&setsp` write no game log row. The maximum is the HP or SP the character had when it entered the
world: there are no stats yet that set a real maximum. The new values are saved with the character; after the next
login the saved value is the maximum.

Differences from the original server: `&getmoney` with a number below 1 adds nothing (the original added up to
4,294,967,295 cen for a negative number), and the client no longer shows "[item] has been obtained." for the last
picked-up item after `&getmoney`. An unknown name or a full inventory answers nothing, as on the original server.

## How a line is read

- Only the first 100 bytes of the line count.
- Words are separated by spaces. A `"` starts or ends a quoted part in which spaces belong to the word; the quote
  itself is dropped. A `\` takes the next character as it is (`\"`, `\\`, `\ `).
- The command word (with its `&`) is at most 20 bytes, and it is case-sensitive: `&Hide` is not a command.
- At most 12 arguments are read, each cut at 32 bytes; more are ignored.
- A number that is not a number reads as 0 (`&dimension x` is dimension 0); digits followed by other characters
  count up to the first non-digit (`12x` is 12).

## The command log

Every `&` line of a GM is written to the server log at level `info`, also an unknown word and a command above the
GM's level:

```
Zone: GM command: character "<name>": "<line>", peer <address>:<port>
```

The line is cut at 100 bytes; bytes that are not printable are written escaped. A kick also writes
`WorldManager: kicked: character "<name>"` on the node of the kicked player's session and
`Zone: connection closed: kicked` for its Zone connection. Lines of characters with admin level 0 are not logged.
