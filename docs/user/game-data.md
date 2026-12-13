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
| `shn/ItemInfoServer.shn` | the server half of every item; an item without a row here is unknown to the server | add an item, change how long a dropped item lies on the ground, make an item a kingdom quest item | [reference](../technical/tables.md#iteminfoserver) |
| `shn/ItemServerEquipTypeInfo.shn` | which equipment slot an item goes into and which slots it also covers | add an item | [reference](../technical/tables.md#itemserverequiptypeinfo) |
| `shn/ItemSort.shn` | the order of the item groups when a player sorts the inventory; `ItemSort_Index` of `shn/ItemInfoServer.shn` names the group of an item | change the order in which the inventory is sorted | [reference](../technical/tables.md#itemsort) |
| `shn/BelongTypeInfo.shn` | what may be done with an item (drop, sell, store, trade, delete) | add an item, forbid dropping or destroying an item | [reference](../technical/tables.md#belongtypeinfo) |
| `shn/ItemMoney.shn` | goods the original sells for other items; the server refuses to sell them | put an item in a shop | [reference](../technical/tables.md#itemmoney) |
| `shn/KQItem.shn` | kingdom quest items with a pick-up limit: how many pieces a character may hold when it picks one up | | [reference](../technical/tables.md#kqitem) |
| `shn/UseClassTypeInfo.shn` | which character classes may use an item | add an item | [reference](../technical/tables.md#useclasstypeinfo) |
| `shn/ItemUseEffect.shn` | what using a consumable does: what a potion heals | change what a potion heals | [reference](../technical/tables.md#itemuseeffect) |
| `shn/ActiveSkill.shn` | the active skills; this version reads only the cooldown (`DlyTime`) of the use skill of an item | change the potion cooldown | [reference](../technical/tables.md#activeskill) |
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
| `tables/World/Field/FieldList.csv` | the maps that run, chat and shout per map, whether items may be dropped on a map | allow or forbid drops on a map | [reference](../technical/tables.md#fieldlist) |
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
`ItemMoney.shn`, `KQItem.shn`, the shop lists in `tables/NPCItemList`, `shn/ItemUseEffect.shn`, `shn/ActiveSkill.shn` and the 27
class level tables `tables/World/Param<Class>Server.csv`.

## Where the client must match

The client has its own copy of 49 tables and sends a checksum of each when a character enters a map (the "Client data
check", see [`operation.md`](operation.md)). `shn/ItemInfo.shn`, `shn/ItemMoney.shn` and `shn/ActiveSkill.shn` are three of them. When you change such a table, ship
the same file to every client: a client with another copy is refused when it enters a map.

## Consumables

An item in the inventory works when the client uses it (double click) if it is a potion: its `Type` in
`shn/ItemInfo.shn` is 1 (a consumable), it has a row in `shn/ItemUseEffect.shn` (`ItemIndex` is its `InxName`), and
the three effects of that row (`UseEffectA`, `UseEffectB`, `UseEffectC`) are only 0 (HP up by the value), 1 (SP up by
the value), 7 (HP and SP up to full) and 6 (nothing). In the 2016 data these are 44 items, for example
`BestLowHpPotion` to `BestHighHpPotion`, the SP potions, `BlackPotion`, and the `Q_HpPotion` and `Q_SpPotion` rows.
Using one takes one piece of the stack and heals up to the character's maximum. Until character stats exist, the
maximum is the HP and SP the character had when it logged in.

- At full HP and SP the client says "The selected item does not have any effect when used." and nothing is taken.
- A second potion before the cooldown ends says "Cannot use the item yet.": the cooldown is the `DlyTime` (ms) of
  the `shn/ActiveSkill.shn` row named by the item's `ItemUseSkill` (`UsePotion`: 3 seconds). A map change and a new
  login end it.
- Every other consumable (skill scrolls, buff and cure potions, mounts, pets, chests, capsules, recall scrolls,
  firecrackers and so on), and the seven potion rows whose item has `Type` 3 (`Q_KingChoco`, `Q_LChoco`, `Q_Fchoco`,
  `Q_ShutianApple`, `Q_EasterEgg`, `Q_PumpkinPudding`, `Q_Turkey`), say "The selected item is not usable." and
  nothing is taken.
- Maps whose `CanItem` in `tables/World/Field/FieldList.csv` is 0 allow no item use.

Each use writes a game log row `item_used` (see [`operation.md`](operation.md), "Game log").

## Common tasks

### Add an item

1. Add a row to `shn/ItemInfo.shn` with an `ID` that no other item has.
2. Add a row with the same `ID` to `shn/ItemInfoServer.shn`. Without it the node does not start, or, with
   `data.strict_references = false` (see [`settings.md`](settings.md)), the item is unknown to the server. Its
   `ItemSort_Index` must be an `ItemSort_Index` of `shn/ItemSort.shn`; otherwise the node does not start (or, with
   `data.strict_references = false`, the item is sorted after every group).
3. `BT_Inx` must be a `BT_Inx` of `shn/BelongTypeInfo.shn`, and `UseClass` a `UseClass` of
   `shn/UseClassTypeInfo.shn`; otherwise the node does not start (or, with `data.strict_references = false`, every
   action with the item is refused).
4. `Class`, `Type`, `Equip` and `ItemFunc` must be values of their sets, listed in the
   [reference](../technical/tables.md#iteminfo); any other number stops the start.
5. An item to be worn needs `ISET_Index` in its `shn/ItemInfoServer.shn` row. It names a row of
   `shn/ItemServerEquipTypeInfo.shn` with a 1 in the column of the slot the item goes into (a 2 marks a slot the item
   also covers: a piece worn there comes off when the item is worn). Without such a row or a 1 the server refuses to
   equip the item.
6. Ship the new `ItemInfo.shn` to every client: it is one of the 49 checked tables, and a client with another copy is
   refused when it enters a map.
7. Start every node again.

### Change a price

1. Change `BuyPrice` (what a merchant asks) or `SellPrice` (what a merchant pays) in the item's row of
   `shn/ItemInfo.shn`.
2. Ship the file to every client, as above.
3. Start every node again.

`BuyPrice` × lot is what a merchant asks, `SellPrice` × lot what it pays (also for a later buy-back). A good is sold
only for cen: with `BuyPrice` 0, with `BuyFame`, `BuyGToken` or `BuyGBCoin` other than 0, or with a row in
`shn/ItemMoney.shn`, the purchase is refused. `SellPrice` 0 means the item cannot be sold. `BuyDemandLv` is the level
a buyer needs, and `MaxLot` caps the lot of one purchase.

### Change the tutorial weapon

1. Edit the row of the class in `tables/TutorialCharacterData/DEFAULT_ITEM.csv`: `ItemID` must be an item of
   `shn/ItemInfo.shn` (and of `shn/ItemInfoServer.shn`). A weapon needs `Equip` 10 or 12 (a hand); otherwise the
   skip of the tutorial is refused and the character cannot enter the world that way.
2. Start every node again.

A character that skips the tutorial gets these items afterwards; characters that already skipped it keep what they have.

### Allow or forbid drops on a map

1. Set `CanItem` in the map's row of `tables/World/Field/FieldList.csv`: `1` lets players drop and destroy items on
   the map, `0` forbids it. On a map with `0` the client is told that items cannot be dropped here (`0x30E`), and a
   map that has no row in the file counts as `0`.
2. No client file changes: `FieldList.csv` is a server table, not one of the 49 checked tables.
3. Start every node again.

### Change the order in which the inventory is sorted

The arrange button of the inventory orders the items by the position of the item's group in `shn/ItemSort.shn` (the
group is the `ItemSort_Index` of its row in `shn/ItemInfoServer.shn`), then by grade (`ItemGradeType` of
`shn/ItemInfo.shn`: charge, mythic, legendary, unique, set, rare, named, normal), then by level (higher first) and
by item ID; empty cells come last.

1. Reorder the rows of `shn/ItemSort.shn`, or set another `ItemSort_Index` in the item's row of
   `shn/ItemInfoServer.shn`.
2. No client file changes: `ItemSort.shn` and `ItemInfoServer.shn` are server tables, not one of the 49 checked tables.
3. Start every node again.

### Change how long a dropped item lies on the ground

1. In the item's row of `shn/ItemInfoServer.shn` (the row with the item's `ID`), set:
   - `looting`: how long, in milliseconds, only the player who dropped the item may pick it up; after that everyone
     may. `0` frees it at once.
   - `Vanish`: how long, in milliseconds after the drop, the item lies on the ground before it vanishes. `0` makes it
     vanish at the next tick of the map (every 100 ms while players are on it).

   A negative value counts as `0`. The times count from the drop even while the map is empty, but the map checks them
   only while players are on it: an item that is due while the map is empty vanishes when the next player enters.
2. No client file changes: `ItemInfoServer.shn` is a server table, not one of the 49 checked tables.
3. Start every node again.

### Forbid dropping or destroying an item

1. Find the item's `BT_Inx` in its row of `shn/ItemInfo.shn`; the rule is the row with that `BT_Inx` in
   `shn/BelongTypeInfo.shn`. Every item with the same `BT_Inx` shares the rule, so to change one item alone give it a
   `BT_Inx` of its own (a new row of `BelongTypeInfo.shn`, see "Add an item"; changing `ItemInfo.shn` means shipping
   it to every client).
2. Set the columns of that row (`0` allows, any other number forbids):
   - `NoDrop` `0`, any `NoDelete`: the item may be dropped (only whole stacks, only items of the inventory).
   - `NoDrop` `1`, `NoDelete` `0`: the item cannot be dropped; the drop opens the destroy menu instead.
   - `NoDrop` `1`, `NoDelete` `1`: the item can be neither dropped nor destroyed; the client is told `0x30D`.
3. A row with `PutOnBelonged` `1` applies only to bound items; an unbound item of that `BT_Inx` follows row `0`.
4. No client file changes: `BelongTypeInfo.shn` is a server table, not one of the 49 checked tables.
5. Start every node again.

### Change a soul stone price, heal or limit

1. Edit the row of the level in `tables/World/Param<Class>Server.csv` of the character class (for example
   `ParamClericServer.csv`): `PriceHPStone` (price of one HP soul stone in cen), `SoulHP` (HP one stone heals),
   `MAXSoulHP` (how many HP stones a character may hold), and `PriceSPStone`, `SoulSP`, `MAXSoulSP` for the SP
   stones.
2. Start every node with the same data directory again.

The client reads these values from the soul stone window and from map entry, so no client file changes.

### Change what a potion heals

1. Edit the item's row in `shn/ItemUseEffect.shn`: `UseValueA` (and B, C) is the HP or SP an effect 0 or 1 gives.
   Keep the effects to 0, 1, 6 and 7, or the item stops working (see "Consumables").
2. Start every node again. `ItemUseEffect.shn` is a server table; no client file changes.

### Change the potion cooldown

1. Change `DlyTime` (milliseconds) of the row `UsePotion` in `shn/ActiveSkill.shn`; another use skill of an item
   (`ItemUseSkill` in `shn/ItemInfo.shn`) has its own row. When the name repeats, the last row counts.
2. Ship the file to every client: it is one of the 49 checked tables.
3. Start every node again.

### Make an item a kingdom quest item

1. In the item's row of `shn/ItemInfoServer.shn` (the row with the item's `ID`), set `KQItem` to `1`.
2. The server then removes the item from the inventory and the equipment of a character at every map login (until
   Kingdom Quests are built, every map counts as a map that is not a kingdom quest map); an item in the account
   storage stays. Each removal writes a game log row `kq_item_removed`.
3. No client file changes: `ItemInfoServer.shn` is a server table, not one of the 49 checked tables.
4. Start every node again.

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

The window shows every good of the list, but a good is sold only when it has a cen price (see "Change a price") and
a class the server can create: furniture, mounts, costume weapons and shields, pets, capsules and cards are not
sold in this version.
