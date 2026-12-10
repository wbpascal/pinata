# Game data

**Warning: text columns are raw bytes.** Every text value of a data table (SHN strings, CSV cells) is in the client's legacy code page. It is never converted to UTF-8, it is not valid UTF-8 in general, and printing it or pattern-matching it as an Elixir string looks like corruption. Code that logs or compares such text converts at that point ([ADR 0006](../adr/0006-game-data-loaded-once-at-start-up.md)). The import writes the bytes unchanged, so an editor of the CSV files must keep them too.

The boundary `GameData` reads the data directory when a node starts and keeps each table in `persistent_term`. The decisions are in [ADR 0005](../adr/0005-server-data-tables-imported-to-csv.md) and ADR 0006; this page describes what is built.

## Data directory

| Path | Content |
|---|---|
| `shn/<Name>.shn`, `shn/View/<Name>.shn` | the SHN tables, byte for byte |
| `tables/…/*.csv` | the server data tables, converted from TXT (below) |
| `LuaScript/`, `Script/`, `ScenarioBookShelf/` | scripts, copied |
| `BlockInfo/`, `AreaBMP/` | geometry, copied; not loaded with the tables, `GameData.BlockData` reads `BlockInfo/` per map |

**File names ignore letter case.** Every file `GameData` opens by a name from a schema, a table or the code goes through `GameData.DataFile.path/2`: per path segment an entry with exactly that name wins, else the first entry of the sorted folder listing that equals it without regard to ASCII letter case, else the name as written (ADR 0006; the data has `linkfield01.shbd`, `linkfield02.shbd` and `wedding.shbd` for the maps `Linkfield01`, `Linkfield02` and `Wedding`). The import does not rename files. Later readers of scripts and other folders must use the same function.

## Geometry files (`BlockInfo/`)

One set of files per map, named after the map. All integers are little-endian `u32`. A cell is 6.25 units wide (8 cells per 50 units); a map is `bytesPerRow × 50` units wide and `rows × 6.25` units high.

| File | Maps (2016 data) | Content | Used by |
|---|---|---|---|
| `<map>.shbd` | 158, every map | Move block bitmap: `bytesPerRow, rows`, then `rows × bytesPerRow` bytes. A set bit is a cell a player cannot stand on. A position outside the map counts as blocked. | The move, stop and pull-back checks of a map instance. Required: a map without it stops the start-up (`Zone.check_maps/1` calls `BlockData.check/2` for every plain field map). |
| `<map>.shab` | 8 | Attack block bitmap, same format. Cells that also block attacks and monster paths. | OR-ed into the move block bitmap at load. Read on its own by monster path finding and fear (milestone 4). |
| `<map>.aid` | 23 | Named areas, no blocking: `n` (at most 256), then per area `char name[32], type`; type 0 is a circle (3 more values), type 1 a rectangle (5 more values, the last an angle in degrees). | Map scripts only. Not read yet. |
| `<map>.sbi` | 32 | Door blocks: `n` (at most 31), then per door `char name[32], x0, y0, x1, y1` (cells; the width is a multiple of 8), `len, offset`; then for every door two images of `len` bytes at `offset`, the closed one first, the open one second. | Closing a door ORs its closed image into that rectangle of the move block bitmap, opening copies the open image over it. Not read yet. |

The shipped `.shbd` files hold every door open: 107 of the 128 door rectangles equal the open image and none equals the closed one. The original server closes all doors when a map loads. Until doors are built, the server leaves them open, because the client is not told about a door either.

### Loader (`GameData.BlockData`)

- `check(data_dir, map_name)`: the `.shbd` exists and its header is well formed (for the node start); the `.shab` is not looked at.
- `load(data_dir, map_name)`: the `.shbd` with the `.shab` OR-ed in; only the merged bitmap is kept (struct `bytes_per_row`, `rows`, `bits`). A missing `.shab` is not an error. `.sbi` and `.aid` are not read. Nothing is cached and nothing logged here; the caller does both.
- A map name is letters, digits, `_` and `-` only (every `MapIDClient` of the 2016 data is); any other name, for example one with `..` or a path separator, is refused before a file is touched, so a name that one day comes from a client cannot leave `BlockInfo/`. `GameData.DataFile.path/2` itself does not check its path; it is called with paths from the code only.
- A header is valid when both numbers are above 0 and the file size is `8 + bytesPerRow × rows`; the `.shab` must have the dimensions of the `.shbd`. Errors are `{:error, message}`; `<file>` is `BlockInfo/` and the name on disk (the asked name when not found):

| Message | When |
|---|---|
| `BlockInfo: <name> is not a map name` | the name has a byte other than a letter, a digit, `_` or `-`, or is empty |
| `<file>: file not found` | the `.shbd` is missing |
| `<file>: <reason>` | another read error |
| `<file>: damaged block data (header <a> x <b>, <size> bytes)` | zero dimension or wrong size |
| `<file>: damaged block data (<size> bytes, no header)` | shorter than 8 bytes |
| `<shab>: damaged block data (header <a> x <b>, <shbd> has <c> x <d>)` | `.shab` of other dimensions |

- Queries (Z02 §2, Z09 §9.2): `blocked?/3` (`mbi_IsMoveBlock`, FUN_0049df70), `free_cell?/3` (`mbi_OccupCellCheck`, FUN_0049e230, radius 1: any of the 3 × 3 cells inside the map and free), `line_blocked?/4` (`sp_MovePathBlockCheck`, FUN_00456a70: `need` consecutive blocked inner steps, default 2, end points never tested). The cell of a coordinate is `div(band(v × 8, 0xFFFFFFFF), 50)` (the `u32` arithmetic of the original), so a negative coordinate is outside the map and outside counts as blocked. The original interpolates with x87 floats; the rebuild uses floats and `round/1`, which differ only on an exact .5 tie, by one unit.
- `Zone.MapInstance` loads the block data of its map at the first entry; `Zone.check_maps/1` checks the header of every plain field map at start-up.

## Import (`mix pinata.import_data <9Data folder> <new data directory>`)

`GameData.Import.run/2` walks every file under `<9Data folder>/Shine` and applies the first rule that matches. Nothing outside `Shine/` is read. All TXT files are converted in memory first; on any error nothing is written. The target must not exist or must be empty (the default database file lives in the data directory, so overwriting is never allowed).

| File | Action |
|---|---|
| `World/ExpRecalculation.txt` | left out (no 2016 binary reads it) |
| `*.shn` in `Shine/`, `View/*.shn` | copied to `shn/` |
| `DefaultCharacterData.txt`, `TutorialCharacterData.txt` | one CSV per `#DEFINE`: `tables/<file>/<DEFINE>.csv` |
| `.txt` under `World/`, `MobRegen/`, `MobRoam/`, `MobAttackSequence/`, `NPCItemList/`, `MobSetting/` | with a `#table`: one table is `tables/<path>.csv`, several are `tables/<path>/<table>.csv`. Without: copied to `tables/<path>` with a warning |
| `LuaScript/`, `ScenarioBookShelf/`, `Script/` (not `.xls`) | copied |
| `BlockInfo/*.shbd,*.aid,*.sbi,*.shab`, `AreaBMP/*.bmp` | copied |
| everything else (`AbState/`, `AIScript/`, `MobBehaviorDescript/`, `*.bdt`, `*.shmd`, `*.shad`, `*.xls`, `*.db`, …) | left out; the task counts them |

### TXT tables (`GameData.Import.Txt`)

The `#`-command format. Lines are split into tokens at bytes below 0x20 and at the bytes a `#delimiter` declared (a space is not one by default). A `;` at the start of a token begins a comment. The first token is the command: `ignore C`, `delimiter C` (from the next line), `exchange FROM TO`, `table NAME`, `columntype T…` (`index`, `string[n]`, `byte`, `word`, `dwrd`, `dword`), `columnname N…`, `record V…`, `recordin TABLE V…`, `end`. A character argument is one byte or `\dNNN`, `\oNNN`, `\xNN`. Values lose the ignore bytes and then go through the exchange map. Number columns are trimmed, must be `-?[0-9]+` or `0x…` (written as decimal). Text values are kept as written (not cut to `n`). Too few values is an error; extra blank values are dropped silently, other extras with a warning. A second table of the same name in one file becomes `NAME.2`, `NAME.3`, …, with a warning.

Table names are limited to `[A-Za-z0-9_][A-Za-z0-9_().-]*` because they become file names; any other name is an error.

Oddities of the 2016 data: `NPCItemList/HednisSkillGrunt.txt` declares `Tab08` twice (so `Tab08.2.csv`); `World/QuestParser.txt` has no `#table` (copied); `World/RecallCoord.txt` line 56 has a blank extra value; the column `TimeLimit(min)` in `World/Quest.txt` has brackets in its name; 8 tables have no rows.

### Character-default scripts (`GameData.Import.Csl`)

`#DEFINE NAME`, one `<INTEGER>` or `<STRING>` line per column, `#ENDDEFINE`, then rows `NAME v v v`. Values are separated by blanks and commas (a trailing comma and a missing comma are both normal), a `"` value runs to the closing quote, `;` starts a comment, `#END` stops. The scripts have no column names; a fixed map supplies them:

| `#DEFINE` | Header |
|---|---|
| `CHARACTER` | `Class,StartMap,StartX,StartY,HP,SP,HPStone,SPStone,Money,InitLV,InitEXP` |
| `TUTORIAL_CHARACTER` | `Class,StartMap,StartX,StartY,HP,SP,HPStone,SPStone,Money` |
| `ITEM`, `DEFAULT_ITEM`, `TUTORIAL_ITEM` | `Class,ItemID,Lot` |
| `SKILL` | `Class,SkillID` |
| `QUEST` | `Class,QuestID` |
| `MAXSHAPE` | `Class,MaxFace,MaxHair,MaxHairColor` |
| `SHORTCUT` | `Class,SlotNo,CodeNo,Value` |

A `#DEFINE` that is not in the map is an error.

### CSV dialect (`GameData.Csv`)

RFC 4180 with a header row: comma separator, `"` quoting with `""`, quoted cells may hold commas, quotes, CR and LF. A cell is quoted only when it needs it. Rows end with LF when written; LF and CRLF are read. Bytes are never interpreted.

## Digest (`GameData.digest/1`)

SHA-256, lower-case hex, over every regular file below the data directory in sorted relative-path order. Per file the hash gets the relative path, a zero byte, the size as 64 bits and the content, so renaming, adding, removing or changing a file changes the digest. Top-level entries whose name starts with `pinata.db` (the default SQLite database and its WAL files) are left out. A symlinked directory is not entered (a link loop would never end), so files behind it are not part of the digest; a symlink to a file is hashed by its content. Only multi-node mode computes it, once at start-up (`Cluster.DataDigest`, see [`cluster.md`](cluster.md)). The imported 2016 `9Data` (222 MB) took 0.4 s on an Apple M1 Pro.

## Client data check (`GameData.ClientData`)

The 49 tables whose checksums the client sends in `0x1801` (`GameData.ClientData.files/0`), each hashed with MD5 over the whole file after its body (from 0x24) is decrypted with the SHN cipher (`GameData.Shn.decrypt/1`), whatever its flag says. Only a node with the Zone part hashes them, once at start (`GameData.load_client_checksums/1`, kept in `persistent_term` under `{GameData, :client_checksums}`, read with `GameData.client_checksums/0`) and logs `GameData: Client data check: 49 tables hashed, <n> ms` (about 0.9 s on an Apple M1 Pro). A missing or unreadable file stops the start (`Invalid game data`). Flow: [`flows/enter-world.md`](flows/enter-world.md).

## Import without Mix (`GameData.Release.import_data/2`)

`bin/pinata eval 'GameData.Release.import_data("<9Data folder>", "<new data directory>")'` does what the Mix task does (the task calls it): it runs `GameData.Import.run/2`, prints each warning, the summary line and the `Next:` line with `IO.puts`, and raises `RuntimeError` with the problems joined by newlines, so the exit status is non-zero.

## Schemas

One module per table, `GameData.<Name>`, implementing `GameData.Schema`: a struct with `@enforce_keys` and a `__schema__/0` map with

- `source`: `{:shn | :csv, path in the data directory}` for one file, or `{:csv_folder, folder in the data directory}` for a folder of tables with the same columns (below),
- `key`: a field name, or `:row` (the 1-based data row number) for a table without a natural key,
- `columns`: `field: {column name in the file, type}`; the type is `:integer`, `:string` or `{:enum, %{number => atom}}`,
- `indexes`: fields with a non-unique index (`GameData.lookup/3`, rows in file order; `GameData.all/1` gives every row of a table in key order),
- `references`: `field: schema`, the value must be a key of that schema's table; or `field: {schema, field}`, the value must be the value of that field in a row of that schema's table (a reference by name).

A schema lists only the columns the server reads. A column of the file that it does not list is ignored; a listed column the file lacks is an error. A table without a schema is not loaded.

**The tables are listed in [`tables.md`](tables.md)**, with their source, key, indexes, columns, types and references. It is generated by `mix pinata.tables_doc` from the schema modules; `GameData.schemas/0` is the list of schema modules, and `test/game_data/tables_doc_test.exs` fails when the file is stale or when a module of the application that exports `__schema__/0` is not in that list.

**Enum columns.** `{:enum, mapping}` reads an integer column (an SHN column must be an integer one) and stores the atom of `mapping`. A number that is not in the mapping is a structural mismatch that stops the start, like a missing column (`<file> row 3: column "Class": 99 is not a value of the enum`). The mappings are the complete enums of the original server, not only the values the data uses.

**References by name.** `field: {Target, :target_field}` needs `:target_field` in the `indexes` of `Target` (else the loader raises `ArgumentError`, a programming error). The comparison is byte for byte, so case-sensitive. When the name repeats in the target, the later row wins (the last row of the index list). A name with no row is a dangling reference under `data.strict_references`, like one by key.

**Folder sources.** `{:csv_folder, path}` reads the `*.csv` files directly in the folder (`<file>.csv`) and one level down (`<file>/<table>.csv`); other files and deeper folders are ignored, and the extension is matched without regard to letter case. This is what the import writes for a TXT folder such as `NPCItemList/`: a TXT file with one table becomes one CSV file and the table name is dropped (ADR 0005), so its table is `""`; a file with several tables becomes a folder. The struct of a folder schema has two more fields, `file` and `table` (the names on disk, not in `columns`, and they may be in `indexes`). The row key is `{file, table, k}`, where `k` is the value of the `key` field, or the row number in that file for `key: :row`. The order of the rows (for the indexes) is the folder entries sorted by name, in a sub-folder the files sorted by name, then the rows as written. In a folder source a `:string` cell `-` is the empty cell: the field is `nil`, it is never checked as a reference, and `GameData.follow/2` returns `:error` for it. Other sources keep `-` as written (`FieldList.sub_from` depends on that). Each file is checked on its own (header, row width, values), and a problem names the single file (`tables/NPCItemList/AdlSmithAlexia/Tab01.csv row 2: …`). With the schema key `files` (a list of names without `.csv`) a folder source reads only `<path>/<name>.csv` for each name, in list order, each as file `name` and table `""`, and nothing else of the folder; a missing one is `<file>: file not found` (`GameData.ClassParam` reads the 27 class files of `tables/World` this way).

### Item tables

`ItemInfo`, `ItemInfoServer`, `ItemServerEquipTypeInfo`, `BelongTypeInfo` and `UseClassTypeInfo` (Z27 §6.1, §6.2). `ItemInfo.id` references `ItemInfoServer`, `ItemInfo.bt_inx` `BelongTypeInfo` and `ItemInfo.use_class` `UseClassTypeInfo`; `ItemInfo.class`, `type`, `equip` and `item_func` are enums.

- `GameData.item/1` is the one read for handlers: it returns the `ItemInfo` row and the `ItemInfoServer` row, or `:error`. An item without a server row is unknown to every handler. In the 2016 data both files have the same 14,989 IDs.
- The original's check of the file position and the row count of `ItemInfoServer` against `ItemInfo` (Z27 §3.2) is not copied: the reference by key does that job.
- A dangling `BT_Inx` or `UseClass` (possible only with `data.strict_references = false`) makes `GameData.follow/2` return `:error`; the handler refuses the action. There is no fallback to belong row 11.
- `ItemServerEquipTypeInfo` (`shn/ItemServerEquipTypeInfo.shn`, read by the Zone part) gives the equipment slot of an item and what it covers: one row per `ItemInfoServer.ISET_Index` (34 rows in the 2016 data), one column per equipment slot, 0 / 1 / 2 (not touched, the item goes here, the item also covers this slot). `GameData.ItemServerEquipTypeInfo.slots/0` lists the 25 slots that have a column and `mark/2` reads one. `ISET_Index` is deliberately not a declared reference: a reference would make every node that loads `ItemInfoServer` (the WorldManager too) load this table, and the original treats an index without a row as "no slot" (`Zone.Equip` refuses with `0x283`). `ItemInfo.weapon_type` (`WeaponType`: 0 none, 16 the invincible hammer) is read by the weapon skin rule of `Zone.Equip` ([`flows/equipment.md`](flows/equipment.md)).
- `GameData.ItemInfo.equip_slot/1` gives the equipment slot number of an `equip` atom (the `ItemEquipEnum` number); `GameData.UseClassTypeInfo.allows?/2` says whether a character class (1 to 27) may use an item of a row.
- Item names in other tables are references by name to `{GameData.ItemInfo, :inx_name}`: case-sensitive, the later row wins (17 `InxName` values repeat in the 2016 data, for example `Q_Pickaxe`), a name with no item is a dangling reference under `data.strict_references`.
- `ItemUseEffect` (`shn/ItemUseEffect.shn`, read by the Zone part) is what using a consumable does, keyed by `ItemIndex`, a reference by name to `ItemInfo`; the three effects are the enum `UseEffectType`; the abstate columns are not read. An item counts only when the row's `ItemIndex` resolves to that item (`Zone.ItemUse`, [`flows/item-use.md`](flows/item-use.md)). `ActiveSkill` (`shn/ActiveSkill.shn`, a client table) is read for `InxName`, `CastTime` and `DlyTime` only; `ID` and `InxName` each repeat once in the 2016 data, so the key is the row and a look-up by name takes the last row. `ItemInfo.ItemUseSkill` names the use skill of an item but is not a reference (`-` and names without a skill occur). `FieldList.CanItem` 0 forbids item use on a map. `ItemUseFunction` (the `AmountHP` / `AmountMP` potions) is not loaded: no handler reads it yet.
- `NpcItemList` (folder `tables/NPCItemList`, read by the Zone part) is the shop list of each merchant: one file or folder per `MobName`, the tabs `TabNN`, six item names per row (`GameData.NpcItemList`, `Zone.Shop`, [`flows/npc-menu.md`](flows/npc-menu.md)). Its columns are deliberately not references: four names of the 2016 data name no item (`ManaBurn13`, `NorHpPotionProd`, `NorSpPotionProd`, `ActiveFeathers03_2`), and a reference would stop the start under `data.strict_references`. `Zone.Shop` resolves the names (the later `ItemInfo` row wins), leaves a name with no item out of the window and names it in a `warning` line at start-up.
- `ItemMoney` (`shn/ItemMoney.shn`, read by the Zone part) is read only to refuse: one column, `IM_ItemIDX`, the goods the original sells for other items (`GameData.ItemMoney`). A good with a row is not sold (`Zone.Shop.price/1`, [`flows/shop.md`](flows/shop.md)); 540 rows in the 2016 data. The column is deliberately not a reference to `ItemInfo`, so that a name with no item cannot stop the start.
- `ItemSort` (`shn/ItemSort.shn`, read where `ItemInfoServer` is, so by the WorldManager and the Zone part) is the order of the item groups for the auto-arrange (`GameData.ItemSort`, 59 rows): the 0-based row position is the original's `ItemSortOrder` (Z27 §3.4, §6.5), read through `GameData.item_sort_order/1`. `ItemInfoServer.ItemSort_Index` names the row of an item (a reference by name, `{GameData.ItemSort, :index}`; a dangling name stops the start as the original's "Invalid ItemSort Index"). Z27-B2 (the row count cut to 8 bits) is not copied. `ItemInfo.ItemGradeType` is read as a number for the grade rank of the sort key. `Zone.Arrange` builds the sort key from both ([`flows/auto-arrange.md`](flows/auto-arrange.md)).
- `KQItem` (`shn/KQItem.shn`, read by the Zone part): `ItemIndex` by name to `ItemInfo`, `PickupLimit`; 2 rows in the 2016 data; used by `Zone.PickUp` for the refusal `0x34A` ([`flows/ground-items.md`](flows/ground-items.md)).
- The other item tables get their schema with the issue whose handler reads them.

### Map tables

`Zone` reads the map tables, `ItemInfo`, `ItemMoney` and `MapInfo`: the map entry shows each worn item by its `Class` (`Zone.Equipment`, [`flows/map-entry.md`](flows/map-entry.md)), and `MapInfo.Sight` is the sight radius of a map instance (128 maps 1600, the others 2000 to 6000; `RouCos04` has no row and gets 0, [`sight.md`](sight.md)). `MobInfo.ID` of the row whose `InxName` is `ShineNPC.MobName` is the mob id of an NPC's appear element (`KDSoccer_MctNPC` on `Eld` has none and is not shown); `LinkTable.MapClient` is the destination shown in a gate's element. `ChrCommon` gives the move speeds (`WalkSpeed`, `RunSpeed`), `FieldList.KQ` the map type of `0x1827` and `FieldList.Fiesta` the machine number of a map (`0x1809` between two map instances of one Zone node with the same number, [`flows/map-change.md`](flows/map-change.md)).

`FieldList`, `ShineNPC` and `LinkTable` are keyed by row because no column is unique. `ActionViewInfo` (`nIndex`, `eActionType`) is read by the emote handlers: an emote id without a row is ignored, and type 2 (charged) is ignored through `0x2020` ([`flows/actions.md`](flows/actions.md)). The map tables have no references; `ShineNPC.Map` is deliberately not one (rows on maps that do not run exist). `GameData.plain_field_maps/0` returns the `FieldList` rows with `KQ = 0` and no sub-map range (`SubFrom` and `SubTo` are `-`), in file order: 88 of 153 rows in the 2016 data. `GameData.count/1` returns the number of rows of a table.

`FieldList.CanItem` and `FieldList.CanStone` (1 = allowed) decide whether items and soul stones may be used on a map ([`flows/soul-stones.md`](flows/soul-stones.md)).

### Class level tables

`ClassParam` is the class level table: the 27 files `tables/World/Param<Class>Server.csv` (table `Param` of the TXT files, struct `PrimaryParameter`, Z12 §2.1 and §3.4), one per class in the class order of `CharClassManager`, 150 rows each, keyed `{file, "", level}`. `GameData.ClassParam.fetch(class, level)` maps the class number 1 to 27 to its file. This version reads only the soul stone columns (`SoulHP`, `MAXSoulHP`, `PriceHPStone`, `SoulSP`, `MAXSoulSP`, `PriceSPStone`: heal, stock limit and price of one stone, [`flows/soul-stones.md`](flows/soul-stones.md)); the stat columns come with milestone 4. A class or level without a row opens no soul stone window. The start-up does not check that each file holds all 150 levels.

## Loading

`GameData.load(data_dir, schemas, strict_references: boolean)` is called by `Pinata.Application` after the settings and before any supervisor. A part declares its tables in `game_data/0` (`Login` none, `WorldManager` twelve and three more through the references of `ItemInfo`, `Zone` twenty); the application loads the union and the schemas they refer to. A missing data directory returns the error that names `mix pinata.import_data`. `GameData.Loader.parse/3` (pure) reads every table and returns **all** problems together; any problem stops the start:

| Problem | Message (starts with the file) |
|---|---|
| file missing | `<file>: file not found` |
| folder missing | `<folder>: folder not found` |
| folder without a table | `<folder>: no CSV file in the folder` |
| two files of a folder with the same file and table name (`B.csv` and `B.CSV`) | `<later file>: same file and table as <earlier file>` |
| column missing | `<file>: column "HP" is missing` |
| SHN column of the wrong type | `<file>: column "HP": expected an integer, the file has a string column` |
| CSV row of the wrong width | `<file> row 3: expected 11 cells, got 10` |
| CSV integer cell | `<file> row 3: column "HP": expected an integer, got "abc"` |
| enum value outside the set | `<file> row 3: column "Class": 99 is not a value of the enum` |
| duplicate key | `<file> row 7: duplicate key 26` |
| dangling reference | `<file> row key 26: column "StartMap" refers to "Nowhere", which is not in <target file>` |
| dangling reference by name | `<file> row key 3: column "Column00" refers to "ManaBurn13", which is no "InxName" of <target file>` |

In a folder source `<file>` is the single file of the folder; in a reference message the source is the folder and the key `{file, table, k}`. A dangling reference is an error when `data.strict_references` is true (the default) and a logged warning when it is false.

## Storage and look-up

Each table is one `persistent_term` entry `{GameData, schema}` with `%{rows: key => struct, indexes: field => value => [struct]}`; only `GameData.load/3` writes it, and there is no reload (a second load in the same VM stores equal terms, which `persistent_term` ignores). Strings are copied so that no row keeps the whole file binary alive.

- `GameData.fetch(schema, key)` returns `{:ok, row} | :error`.
- `GameData.lookup(schema, field, value)` returns the rows of an index, `[]` for none.
- `GameData.follow(row, field)` returns `{:ok, target_row} | :error`, by key or by name (the later row wins); it can be `:error` in lenient mode and for the empty cell (`nil`) of a folder table.
- `GameData.item(id)` returns `{:ok, {item_info, item_info_server}} | :error`.

All of them raise when the schema's table was not loaded: the part forgot to declare it.

## Measured

At every start the node logs `GameData: <tables> tables, <rows> rows, <ms> ms, <bytes> bytes`. The three runs of `mix run -e ':ok'` on the imported 2016 data set (2026-11-18, Apple M1 Pro, macOS 27.2.1, Elixir 1.20.5 on OTP 29, `MIX_ENV=dev`), parse of the eleven tables (measured before `BadNameFilter` was added):

```
GameData: 11 tables, 15846 rows, 380 ms, 2796448 bytes
GameData: 11 tables, 15846 rows, 374 ms, 2796448 bytes
GameData: 11 tables, 15846 rows, 385 ms, 2796448 bytes
```

Bytes are `:erts_debug.flat_size/1` times the word size; it leaves out binaries over 64 bytes, which are shared. The import itself (`mix pinata.import_data`, 981 CSV files, 997 copied files, 222 MB) took about 8 s.

## Not built yet

The MD5 of the 49 checksummed client data tables, a map instance that uses the block data (`.shab` on its own, `.sbi` and `.aid` are not read), and tables for everything other than character creation (ADR 0006).
