# Game data

A node reads these files of its data directory once, at start. After you change one, start every node again; in
multi-node mode every node must have the same data directory (see [`multi-node.md`](multi-node.md)). A missing or
damaged file stops the start with the file and the row (see [`install.md`](install.md), "Start-up errors"). Text in
the tables is in the client's code page, not UTF-8: use an editor that keeps the bytes as they are.

Files that are not listed here are not read yet, and changing them has no effect.

## Files read at start

| File | What it is for | Tasks | Columns read |
|---|---|---|---|
| `shn/SingleData.shn` | single settings of character creation (`ChrLevel_CanCreateSen`) | | [reference](../technical/tables.md#singledata) |
| `shn/BadNameFilter.shn` | names a new character may not have | | [reference](../technical/tables.md#badnamefilter) |
| `shn/MapInfo.shn` | maps: start map of a new character, sight radius, shown name, `&linkto` point | | [reference](../technical/tables.md#mapinfo) |
| `shn/ItemInfo.shn` | items: class, type, equipment slot, stack size, level, prices | add an item, change a price | [reference](../technical/tables.md#iteminfo) |
| `shn/ItemInfoServer.shn` | the server half of every item; an item without a row here is unknown to the server | add an item | [reference](../technical/tables.md#iteminfoserver) |
| `shn/BelongTypeInfo.shn` | what may be done with an item (drop, sell, store, trade, delete) | add an item | [reference](../technical/tables.md#belongtypeinfo) |
| `shn/UseClassTypeInfo.shn` | which character classes may use an item | add an item | [reference](../technical/tables.md#useclasstypeinfo) |
| `shn/HairInfo.shn` | hair styles of character creation | | [reference](../technical/tables.md#hairinfo) |
| `shn/HairColorInfo.shn` | hair colours of character creation | | [reference](../technical/tables.md#haircolorinfo) |
| `shn/FaceInfo.shn` | faces of character creation | | [reference](../technical/tables.md#faceinfo) |
| `shn/ActionViewInfo.shn` | emotes | | [reference](../technical/tables.md#actionviewinfo) |
| `tables/DefaultCharacterData/CHARACTER.csv` | start map, position and values of a new character per class | | [reference](../technical/tables.md#chardefault) |
| `tables/DefaultCharacterData/ITEM.csv` | starting items per class | | [reference](../technical/tables.md#chardefaultitem) |
| `tables/DefaultCharacterData/SKILL.csv` | starting skills per class | | [reference](../technical/tables.md#chardefaultskill) |
| `tables/DefaultCharacterData/QUEST.csv` | starting quests per class | | [reference](../technical/tables.md#chardefaultquest) |
| `tables/DefaultCharacterData/SHORTCUT.csv` | starting shortcuts per class | | [reference](../technical/tables.md#chardefaultshortcut) |
| `tables/TutorialCharacterData/DEFAULT_ITEM.csv` | items a character gets when it skips the tutorial, per class | change the tutorial weapon | [reference](../technical/tables.md#tutorialdefaultitem) |
| `tables/World/Field/FieldList.csv` | the maps that run, chat and shout per map | | [reference](../technical/tables.md#fieldlist) |
| `tables/World/NPC/ShineNPC.csv` | NPCs on the maps | | [reference](../technical/tables.md#shinenpc) |
| `tables/World/NPC/LinkTable.csv` | destinations of gates | | [reference](../technical/tables.md#linktable) |
| `tables/NPCItemList` | the shop list of each merchant: one file or folder per merchant, named after its `MobName` | put an item in a shop | [reference](../technical/tables.md#npcitemlist) |
| `tables/World/ChrCommon/Common.csv` | move speeds, shout level and delay | | [reference](../technical/tables.md#chrcommon) |
| `tables/World` (the 27 files `Param<Class>Server.csv`) | per class and level: heal, stock limit and price of the HP and SP soul stones | change a soul stone price | [reference](../technical/tables.md#classparam) |
| `shn/MobInfo.shn` | how an NPC is shown | | [reference](../technical/tables.md#mobinfo) |
| `shn/TownPortal.shn` | destinations of the town portal | | [reference](../technical/tables.md#townportal) |
| `shn/SpamerPenalty.shn` | penalties of the chat spam filter | | [reference](../technical/tables.md#spamerpenalty) |
| `shn/SpamerPenaltyRule.shn` | the rule of the chat spam filter | | [reference](../technical/tables.md#spamerpenaltyrule) |

A node with the WorldManager part reads the character creation tables, `tables/TutorialCharacterData/DEFAULT_ITEM.csv`
and the four item tables; a node with the Zone part reads the map tables, `MapInfo.shn`, the four item tables, the
shop lists in `tables/NPCItemList` and the 27 class level tables `tables/World/Param<Class>Server.csv`.

## Where the client must match

The client has its own copy of 49 tables and sends a checksum of each when a character enters a map (the "Client data
check", see [`operation.md`](operation.md)). `shn/ItemInfo.shn` is one of them. When you change such a table, ship
the same file to every client: a client with another copy is refused when it enters a map.

## Common tasks

### Add an item

1. Add a row to `shn/ItemInfo.shn` with an `ID` that no other item has.
2. Add a row with the same `ID` to `shn/ItemInfoServer.shn`. Without it the node does not start, or, with
   `data.strict_references = false` (see [`settings.md`](settings.md)), the item is unknown to the server.
3. `BT_Inx` must be a `BT_Inx` of `shn/BelongTypeInfo.shn`, and `UseClass` a `UseClass` of
   `shn/UseClassTypeInfo.shn`; otherwise the node does not start (or, with `data.strict_references = false`, every
   action with the item is refused).
4. `Class`, `Type`, `Equip` and `ItemFunc` must be values of their sets, listed in the
   [reference](../technical/tables.md#iteminfo); any other number stops the start.
5. Ship the new `ItemInfo.shn` to every client: it is one of the 49 checked tables, and a client with another copy is
   refused when it enters a map.
6. Start every node again.

### Change a price

1. Change `BuyPrice` (what a merchant asks) or `SellPrice` (what a merchant pays) in the item's row of
   `shn/ItemInfo.shn`.
2. Ship the file to every client, as above.
3. Start every node again.

This version loads the prices; buying and selling at merchants come with the merchant work of this milestone, so a
changed price has no effect in the game yet.

### Change the tutorial weapon

1. Edit the row of the class in `tables/TutorialCharacterData/DEFAULT_ITEM.csv`: `ItemID` must be an item of
   `shn/ItemInfo.shn` (and of `shn/ItemInfoServer.shn`). A weapon needs `Equip` 10 or 12 (a hand); otherwise the
   skip of the tutorial is refused and the character cannot enter the world that way.
2. Start every node again.

A character that skips the tutorial gets these items afterwards; characters that already skipped it keep what they have.

### Change a soul stone price, heal or limit

1. Edit the row of the level in `tables/World/Param<Class>Server.csv` of the character class (for example
   `ParamClericServer.csv`): `PriceHPStone` (price of one HP soul stone in cen), `SoulHP` (HP one stone heals),
   `MAXSoulHP` (how many HP stones a character may hold), and `PriceSPStone`, `SoulSP`, `MAXSoulSP` for the SP
   stones.
2. Start every node with the same data directory again.

The client reads these values from the soul stone window and from map entry, so no client file changes.

### Put an item in a shop

1. Find the merchant in `tables/World/NPC/ShineNPC.csv`: a row with `Role` `Merchant` and `RoleArg0` `Item`,
   `WeaponTitle`, `Weapon` or `Skill`. Its `MobName` names its shop list.
2. The shop list is `tables/NPCItemList/<MobName>.csv` (one tab) or the folder `tables/NPCItemList/<MobName>/` with
   one file per tab of the shop window: `Tab00.csv`, `Tab01.csv`, and so on. Only files named `Tab` plus two digits
   count; any other file in the folder is read but not sold.
3. Write the item's `InxName` (as in `shn/ItemInfo.shn`, letter case included) over a `-` cell, or add a row with the
   next `Rec`. Each row is one line of six cells in the window; a `-` cell stays empty.
4. A new merchant needs a file or folder named after its `MobName`, letter case included.
5. A name that is no item, and a merchant without a shop list, are not sold; each writes a `warning` line at start:

   ```
   [warning] Zone: shop list of BeraSkillHal: no item named ManaBurn13, left out
   [warning] Zone: merchant UrgSwaItemMct sells nothing: no shop list in tables/NPCItemList
   ```

6. No client file changes, but the item must be in the client's `ItemInfo.shn` (see "Add an item").
7. Start every node again.

This version opens the shop window with the goods of the list; buying and selling come with a later change of this
milestone.
