# Persistence

The `Persistence` boundary is the only code that names a repo, a schema or a query ([ADR 0004](../adr/0004-one-database-guarded-updates-no-row-locks.md)). Other parts call its functions and read tagged results.

## Modules

| Module | What |
|---|---|
| `Persistence` | the public operations (`create_account/2`, `check_login/2`, `set_blocked/2`, `set_login_able/2`, `list_characters/2`, `load_character/3`, `load_items/3`, `create_character/1`, `delete_character/3`, `restore_character/1`, `rename_character/4`, `grant_rename_right/3`, `rename_character_by_right/4`, `place_characters/2`, `set_admin_level/3`, `skip_tutorial/4`, `save_character/4`), each one `repo.transact` |
| `Persistence.Supervisor` | passes `game_log.enabled` to `Persistence.GameLog`, starts the repo and the migration step |
| `Persistence.Repo` | private: maps `database.url` to a repo module and its config; `active/0` |
| `Persistence.Repo.Postgres`, `Persistence.Repo.SQLite` | the two Ecto repos |
| `Persistence.Migrations` | private: start-up migration step |
| `Persistence.Account` | private: schema and name rules |
| `Persistence.Character`, `Persistence.ItemInstance`, `Persistence.Skill`, `Persistence.Shortcut` | private: schemas of `characters`, `item_instances`, `character_skills` and `character_shortcuts` |
| `Persistence.ItemOperation` | private: `run/4`, the one helper that runs the statements of an item operation ("Item operations" below) |
| `Persistence.GameLog` | private: schema of `game_log`, the writer `write/4` and the switch `game_log.enabled` |
| `Persistence.Password` | private: PBKDF2 hashing |
| `Persistence.Release` | operator commands without Mix; the `mix pinata.*` tasks only call it |

`Persistence.Repo.configure/1` puts the repo config into the application environment, because `Ecto.Migrator.with_repo/3` starts a repo from there, and records the chosen repo as `:persistence_repo`. SQLite runs with `default_transaction_mode: :immediate`, `pool_size: 1` and `queue_target: 5_000`: SQLite has one writer, so further connections would only wait on its lock and fail after the busy timeout, and a queued request is dropped only after about 10 s instead of 100 ms (found by the load run under a busy CPU).

## Start-up

```mermaid
flowchart TD
    A[Settings: database.url] --> B[Repo.configure]
    B -- error --> X[print message, node does not start]
    B --> C[start repo]
    C --> D[Migrations step]
    D -- SQLite --> E[migrate, :ignore]
    D -- PostgreSQL, none pending --> E
    D -- PostgreSQL, pending --> F[print message, node does not start]
```

## The accounts table

| Column | Type | Meaning |
|---|---|---|
| `id` | integer, primary key | the user number |
| `name` | string | as given at creation |
| `name_key` | string, unique | `name` without trailing spaces, ASCII letters lower-cased |
| `password_hash` | binary | PBKDF2-HMAC-SHA256, 32 bytes |
| `password_salt` | binary | 16 bytes from `Random.bytes/1` |
| `password_iterations` | integer | iterations used for this hash |
| `blocked` | boolean | the account is banned; default false |
| `login_able` | boolean | the account may enter; default true |

The name key models SQL Server's default comparison, case-insensitive and blind to trailing spaces of the original (*inferred*). A valid name has 1 to 255 bytes in `0x21..0x7E`; `check_login` never fails on odd bytes, such a name is `:unknown`.

## The characters table

| Column | Type | Check |
|---|---|---|
| `id` | integer, primary key | 1 to 4294967295 |
| `world_id` | integer | 0 to 255 |
| `account_id` | references `accounts`, delete cascade | |
| `slot` | integer | 0 to 5 |
| `name` | binary | 1 to 20 bytes (the original accepts any non-space bytes) |
| `name_key` | binary | `name` with ASCII letters lower-cased |
| `level` | integer, default 1 | 1 to 255 |
| `login_map` | string | 1 to 12 characters |
| `race`, `class`, `gender` | integer | 0 to 3, 0 to 31, 0 to 1 |
| `hair`, `hair_color`, `face` | integer | 0 to 255 |
| `kq_map` | string, default `""` | at most 12 characters |
| `kq_x`, `kq_y` | bigint, default 0 | 0 to 4294967295 |
| `kq_date` | utc_datetime | the time of the last save (the character list shows it) |
| `tutorial_state` | integer | 0 to 3 |
| `tutorial_step` | integer, default 0 | 0 to 255 |
| `exp` | bigint, default 0 | at least 0 |
| `login_x`, `login_y` | bigint, default 0 | 0 to 4294967295; the position the character logs in at |
| `hp`, `sp`, `money` | bigint, default 0 | at least 0 |
| `hp_stones`, `sp_stones` | integer, default 0 | at least 0 |
| `play_minutes` | bigint, default 0 | at least 0; whole minutes in the world, added at each leave |
| `logout_at` | utc_datetime, nullable | the last leave; none for a character that never left the world |
| `admin_level` | integer, default 0 | 0 to 255; above 0 the character is a GM ([`flows/gm-commands.md`](flows/gm-commands.md)) |
| `deleted_at` | utc_datetime, nullable | set by the delete; none for a live character |
| `rename_right` | boolean, not null, default false | the rename right: set by a rename item (`grant_rename_right/3`), spent by the rename on the character list (`rename_character_by_right/4`) |
| `rename_resets_relations` | boolean, not null, default false | set with the right by the premium rename item (`F_ChangeRelation`); nothing reads it yet |

Unique indexes with Ecto's default names: `(world_id, account_id, slot)` and `(world_id, name_key)`, both partial (`WHERE deleted_at IS NULL`), so a deleted character holds neither its slot nor its name. `deleted_at` and the partial indexes come from `20261209000000_soft_delete_characters`, which adds the column, drops the two indexes and creates them again (no `modify`). Every query on `characters` starts from `Persistence.Character.live/0` (the join of `list_characters/2` filters the same way); only `restore_character/1` reads a deleted row. `play_minutes` and `logout_at` come from the second migration of the table (`20261122000000_add_character_play_time`), which adds both columns and the check of `play_minutes` the same way. `admin_level` comes from the third
(`20261126000000_add_character_admin_level`), with its check the same way. `rename_right` and
`rename_resets_relations` come from `20261210000000_add_character_rename_right`.

Checks work on both adapters through one list per table in the migration: SQLite takes a check only as the `check:` option of a column, PostgreSQL ignores that option and gets a `create constraint` per check when the adapter is PostgreSQL (SQLite cannot add constraints later).

## The item_instances table

One row per stored item instance ([ADR 0015](../adr/0015-items-are-written-per-operation-database-first.md)): the inventory (box 9), the equipment (box 8, `slot` the `ItemEquipEnum` number), the mini house (box 12) and the account storage (box 6). An item on the ground or in a buy-back list has no row.

| Column | Type | Check |
|---|---|---|
| `id` | bigint, primary key | the item key: issued by the database, never reused |
| `world_id` | integer | 0 to 255 |
| `account_id` | references `accounts`, delete cascade | |
| `character_id` | references `characters`, delete cascade, nullable | null exactly when `box` is 6 |
| `box` | integer | 0 to 63 (the 6 bits of the wire location) |
| `slot` | integer | -1 to 1023 (10 bits on the wire; -1 is the parking slot of an exchange) |
| `item_id` | integer | 0 to 65535 |
| `lot` | integer, default 1 | at least 1 |
| `upgrade` | integer, default 0 | 0 to 255 |
| `expires_at` | `utc_datetime`, nullable | |
| `attributes` | `:map`, default `{}` | |

Unique indexes with Ecto's default names: `(character_id, box, slot)` and `(world_id, account_id, slot)` where `character_id IS NULL` (the account storage of a world). The key is never issued twice: SQLite gets `INTEGER PRIMARY KEY AUTOINCREMENT` for the `:bigserial` key, so the key of a deleted highest row is not issued again; a PostgreSQL sequence never reuses a value. An instance inserted again under its old key (pick-up, buy-back) keeps it.

`attributes` holds the fields of the item's attribute that differ from the default of its class, with JSON values; `lot`, `upgrade` and the end time are columns ([`protocol.md`](protocol.md), "Item attributes"). `Persistence` stores the map as it gets it and does not read it. `expires_at` is UTC in whole seconds: the item operations cut a time from `Clock` to the second before they write it, because the wire carries no fraction of a second; the wire shows `Clock.local_time/1` of it. An end time that never comes is the attribute `"end_time": "never"` with `expires_at` null; an end time not started is null without that attribute.

The migration `20261208000000_create_item_instances` (version 0.3.0) creates the table, copies every row of the old table `items` (`character_id`, `storage` as `box`, `slot`, `item_id`, `lot`, `upgrade`, with the world and account of the character; in the order of character, box and slot, so each row gets its key) and drops `items`. It has `up/0` only: the copy cannot be reversed.

## Item operations

`Persistence.ItemOperation.run(repo, now, statements, log)` runs the statements of one item operation inside the caller's `repo.transact` ([ADR 0015](../adr/0015-items-are-written-per-operation-database-first.md), [ADR 0004](../adr/0004-one-database-guarded-updates-no-row-locks.md)); every item operation of `Persistence` goes through it and writes its own game log type. Statement kinds:

| Statement | What |
|---|---|
| `{:cen, %{world_id, character_id, expected, new}}` | `update_all` of `money` where the character's id, world and the expected balance match, of a live character (a deleted one is a mismatch) |
| `{:create, new}` | a check that the cell is free (and the key unused when `new` has a `:key`), then one `insert_all` returning the key |
| `{:delete, expected}` | `delete_all` guarded by key, world, account, character (null for the account storage), box, slot and lot |
| `{:change, expected, changes}` | with a change of character, box or slot a check that the target cell is free, then `update_all` with the guard of `:delete` |

Order rule: every `:cen` stands before every instance statement, in strictly ascending `character_id`; the keys of the instance statements ascend in the order of their first appearance, and a key may appear again later (an exchange parks the lower key at slot -1, moves the higher one, then moves the lower one). Statements run in the given order. A broken rule, or a call outside a transaction, raises `ArgumentError`. An affected-row count other than 1 or an occupied cell stops the run with `{:error, :mismatch}`, which the caller returns from its transaction, so it rolls back. A unique violation that passes the checks (a race on PostgreSQL) raises and becomes `{:error, :database}` with a logged line. After the last statement `log` gets the created keys in statement order and returns the game log rows, written through `Persistence.GameLog.write/4` in the same transaction. No `lock:`, no fragment, no upsert.

## The character_skills and character_shortcuts tables

`character_skills`: `character_id` (references `characters`, delete cascade) and `skill_id` (0 to 65535), unique `(character_id, skill_id)`. `character_shortcuts`: `character_id`, `slot`, `code` (integer) and `value` (bigint), all at least 0, unique `(character_id, slot)`. Both are filled from the defaults at creation.

## The game_log table

`id` (bigint, primary key), `logged_at` (`utc_datetime`, not null), `type` (string, not null), `account_id`, `character_id`, `actor_account_id` (bigint), `map` (string), `item_key` (bigint), `item_id` (integer), `count`, `cen_delta`, `cen_after`, `other_character_id` (bigint) and `details` (`:map`: `jsonb` on PostgreSQL, JSON text on SQLite). Every column but `logged_at` and `type` is nullable: a column that does not apply to an event type is null. Two indexes with Ecto's default names: `(character_id, id)` and `(item_key, id)`. No foreign keys, on purpose: a row outlives its character and its account (the foreign keys of `characters` cascade), and `item_key` names items that may be gone. The layout is a documented interface ([`operation.md`](../user/operation.md), "Game log"); a change to it gets a changelog line.

## Game log

[ADR 0014](../adr/0014-the-game-log-is-a-table-written-in-the-transaction-of-the-action.md). `Persistence.GameLog.write(repo, type, logged_at, fields)` is the one writer. An operation that changes stored state calls it inside its own `repo.transact`, as its last statement, and returns its `{:error, :database}`; a database error raises and the transaction of the operation rolls back and writes the `error` line `Persistence: the database failed in <operation>`. So a row exists exactly when its action committed. `logged_at` is set by the operation from `Clock.system_time(:second)`, once per operation. Handlers pass no event.

The switch: `Persistence.Supervisor.start_link/1` calls `Persistence.GameLog.configure/1` with `game_log.enabled` at every start (application environment `:game_log_enabled`); `write/4` then writes nothing. Without a start (release commands) the log is on.

The event types are a closed set in `Persistence.GameLog` (`@types`), stored as text: `character_created` (`create_character/1`), `character_deleted` (`delete_character/3`), `world_entered` (`load_character/3`), `world_left` (`save_character/4` with `{:leave, minutes}`), `item_created` (`create_character/1`, one per starting item; `skip_tutorial/4`, one per tutorial item), `rename_right_granted` (`grant_rename_right/3`), `character_renamed` (`rename_character_by_right/4`). A new type is added to `@types` and to the type `type()` by the issue that logs it, with its row in `operation.md`. Rule: one test per operation asserts its whole row (`test/persistence/game_log_test.exs`), one that the operation writes none with the log off, and one that a failing insert rolls the action back.

## Create

`create_character/1` is one transaction of guarded statements: a check that the slot is free (`{:error, :slot_in_use}`), the insert of the character (a unique-index violation on the name is `{:error, :name_taken}`, on the slot `{:error, :slot_in_use}`, so the slot is reported before the name), then one `insert_all` for the skills and one for the shortcuts, each matched against its row count, then the starting items through `Persistence.ItemOperation` (one `:create` per item, `upgrade` 0, no end time, no attributes). Two starting items in one cell (possible only with bad game data) are `{:error, :database}` with the line `Persistence: the database failed in create_character: a starting item cell is occupied`. Any other failure is `{:error, :database}` with a logged line. A refusal leaves the transaction, so on PostgreSQL the next statement of the connection works (D02-B2 fixed). The name key is `Persistence.Character.name_key/1`; the same name is allowed in another world. `kq_date` is the creation time. Last in the transaction, the game log row `character_created` (`details` `{"slot": n}`) and one row `item_created` per starting item (`item_key`, `item_id`, `count` the lot, `details` `{"box": b, "slot": s}`), all with `kq_date` as their `logged_at`.

## Rename

`rename_character/4` is one transaction: it reads the character by `(world_id, account_id, slot)` and updates `name` and `name_key` by id. No row is `{:error, :not_found}`; a violation of the unique index on `(world_id, name_key)` is `{:error, :name_taken}` (the name is unique per world, ASCII letter case ignored; P02-B42 fixed); anything else is `{:error, :database}` with a logged line. It neither needs nor clears the rename right and writes no game log row. Flow: [`flows/character-rename.md`](flows/character-rename.md).

`grant_rename_right/3` (the rename item, `Zone.RenameItem`) is one transaction: one guarded `update_all` on the live character by `(id, world_id, account_id)` and `rename_right = false` sets `rename_right` and `rename_resets_relations`; no row is `{:error, :already_granted}` when the character exists, else `{:error, :not_found}`. Then the rename item through `Persistence.ItemOperation` (the characters row before the instance row): `{:delete, expected}` at lot 1, else `{:change, expected, %{lot: lot - 1}}`, guarded by key, owner, cell and lot (`{:error, :mismatch}`, which rolls the right back). Last the game log row `rename_right_granted` (`item_key`, `item_id`, `count` 1, `details` `{"box": 9, "slot": s, "lot_after": n, "resets_relations": bool}`).

`rename_character_by_right/4` (`0xB409`) is one transaction: it reads the live character by `(world_id, account_id, slot)` (none is `{:error, :not_found}`; `rename_right` false is `{:error, :no_right}`; a name byte-equal to the stored one is `{:error, :name_taken}`), then one guarded update `WHERE id = ? AND rename_right = TRUE` (the changeset's `filters`) that sets `name`, `name_key` and both rename columns to false: a unique-index violation is `{:error, :name_taken}`, a stale row `{:error, :no_right}`. Last the game log row `character_renamed` (`details` `{"slot": n, "old_name": hex, "new_name": hex, "resets_relations": bool}`; names as lower-case hex of their bytes, which need not be UTF-8). The right stays on every error.

`place_characters/2` (the operator command of the load run, [`load-run.md`](load-run.md)) is one transaction: one guarded `update_all` per entry on `characters` by `(world_id, name_key)`, in `name_key` order, setting `login_map`, `login_x` and `login_y`. An entry with no row leaves the transaction with `{:error, {:no_character, name}}` and nothing is changed; a database failure is `{:error, :database}` with a logged line.

`set_admin_level/3` (the operator command `Persistence.Release.set_admin_level/3`) is one transaction with one guarded `update_all` on `characters` by `(world_id, name_key)` setting `admin_level`; no row is `{:error, :unknown}`, a failure `{:error, :database}` with a logged line. A character in the world keeps the level it was loaded with until its next login.

## Map entry

`load_character/3` (the Zone at the entry into the world, once per entry; a map change does not call it) is one transaction with one read, the character by `(world_id, account_id, id)`, then the game log row `world_entered` (`map` the stored map), so it is a write transaction. It returns the stored values the map-entry burst sends (level, experience, position, HP, SP, stones, look, admin level), without items and cen; no row is `{:error, :not_found}` and writes no game log row, a failure `{:error, :database}`.

`load_items/3` (the Zone at every map login: a first entry and the new connection of a map change) is one transaction with two reads and no write: the cen (`money`) of the character by `(world_id, account_id, id)` and its item instances of boxes 9 (inventory) and 8 (equipment), ordered by box and slot, each as `item_instance()` (`key` is the item key `id`, the slot, item ID, lot, upgrade, `expires_at` and the stored attributes). No character row is `{:error, :not_found}`, a failure `{:error, :database}`. The Zone connection holds the result as `Zone.Items` (ADR 0015); the periodic save and the hand-over of a map change carry no items and no cen.

`list_characters/2` and `create_character/1` return the equipment as one type, `Persistence.Equipment`; the Zone builds the same type from its item state (`Zone.Items.equipment/1`): the equipped items (box 8) keyed by slot. Its reads are `item_id/2` (`0xFFFF` for an empty slot), `upgrade/2` (the low four bits, 0 for an empty slot) and `worn/1` (the worn items in slot order); `look_slots/0` is the order of the 20 slots of the equipment look, shared by `0x0C14` (`WorldManager.Avatar`) and `0x1C06` (`Zone.Sight`).

## Save

`save_character/4` (the Zone, flow: [`flows/leave-world.md`](flows/leave-world.md)) is one transaction with one guarded `update_all` on `characters` by `(world_id, id)`. It sets `login_map`, `login_x`, `login_y`, `hp`, `sp` and `kq_date` (now, as the original's `p_Char_SaveLocation` sets `dKQDate`). The kind `:auto` (auto-save) stops there; `{:leave, minutes}` and `{:map_change, minutes}` (the save of a map change that reconnects, `Zone.Presence.depart/2`) also set `logout_at` to now and add `minutes` to `play_minutes` (`inc:`). After the update, `{:leave, minutes}` alone reads the `account_id` of the row and writes the game log row `world_left` (`map` the saved map, `details` `{"play_minutes": n}`); `:auto` and `{:map_change, minutes}` write none (a map change is never logged). No other column is touched, so columns a later issue adds keep their values. One affected row is `:ok`, none (the row was deleted) `{:error, :not_found}`, any other failure `{:error, :database}` with a logged line. It runs in the Zone connection process, never in the map instance.

## Tutorial skip

`skip_tutorial/4` takes the tutorial items the handler placed (`WorldManager.StartingItems`, rows of `tables/TutorialCharacterData/DEFAULT_ITEM.csv` of the class). It is one transaction: it reads the id of the character by `(world_id, account_id, slot)` and `tutorial_state = 0` (no row is `{:error, :not_found}`), runs one guarded `update_all` setting `tutorial_state` to 2 (none affected is `{:error, :not_found}`), checks the target cell (`character_id`, `box`, `slot`) of each item, and stores the free ones with `Persistence.ItemOperation` (upgrade 0, no expiry, default attribute) with one game log row `item_created` per stored item. An item whose cell is occupied is not stored (D02 §8, "Duplicate Inven Cell ... (Skipped)"); the result `{:ok, occupied}` lists these and the WorldManager writes one `warning` line per item. A mismatch of `ItemOperation` (a cell taken meanwhile) is `{:error, :database}` with the `error` line `Persistence: the database failed in skip_tutorial: a tutorial item cell is occupied`; any other failure is `{:error, :database}` with a logged line, and the transaction rolls back. Flow: [`flows/enter-world.md`](flows/enter-world.md).

## Delete

`delete_character/3` is one transaction: it reads the id of the character by `(world_id, account_id, slot)` among the live characters (no row is `{:error, :not_found}`), sets `deleted_at` to now with one guarded `update_all` by id on a live row (one affected row goes on, none is `{:error, :not_found}`) and writes the one game log row `character_deleted` (`details` `{"slot": n}`; none per item instance), then `:ok` (D02-B4 fixed: one transaction). The row stays, and so do its `item_instances`, `character_skills` and `character_shortcuts`; the partial unique indexes free its slot and its name at once. The server never purges a deleted character: the administrator removes it with a `DELETE` statement, and the foreign keys cascade then ([`operation.md`](../user/operation.md), "Deleted characters"). `{:error, :guild_master}` is reserved for the guild milestone; nothing returns it yet. Any other failure is `{:error, :database}` with a logged line. Flow: [`flows/character-delete.md`](flows/character-delete.md).

## Restore

`restore_character/1` (the operator command `Persistence.Release.restore_character/1`) is one transaction of four statements: it reads the character by id without the live filter (no row is `{:error, :not_found}`, a row without `deleted_at` is `{:error, :not_deleted}`); it checks that no live character of the world and account has the slot (`{:error, :slot_in_use}`, checked first); it checks that no live character of the world has the `name_key` (`{:error, :name_taken}`); and it clears `deleted_at` with one guarded `update_all` by id and `deleted_at IS NOT NULL` (one affected row is `{:ok, %{world_id, account_id, slot}}`, none `{:error, :not_deleted}`). It writes no game log row. On PostgreSQL another connection may take the slot or the name between the checks and the update: the partial unique index then refuses the update, which ends as `{:error, :database}` with a logged line.

### Not carried over from the original (D02 section 3.1 to 3.2)

- [ ] `bDeleted` / `dDeletedDate`: the rebuild has `deleted_at` instead, and a deleted character is never listed, so the `delinfo` of the character list stays zero.
- [ ] `nKQHandle`: no Kingdom Quest instance exists; the wire value is constant.
- [ ] `nKQD`.
- [x] `tCharacterChangeID`: one rename right per character in two columns of `characters` (`rename_right`, `rename_resets_relations`), no row table; the character list sends `nRowNo` 1 with the right.
- [ ] The account-wide tutorial skip of `usp_Tutorial_getIsSkip`.
- [ ] Quests of the defaults (the 2016 data has none; the table comes with the quest milestone), `tCharacterOptions` and the key map. Item keys and item attributes are stored since 0.3.0 (`item_instances`); a starting item has the default attribute of its class.
- [ ] `nAdminLevel`, `nCreateWorld`.

## Passwords

The default is 600,000 iterations; `Application.get_env(:pinata, :password_iterations, 600_000)` lets tests lower it. The compare uses `:crypto.hash_equals/2`. An unknown name still costs one derivation (zero salt) so the time does not tell.

`Persistence` hashes the password bytes it gets. The 2016 client sends 32 lower-case hex characters, the MD5 of the typed password, in `0x0C5A` (`docs/protocol/capture-validation.md` section 16.3), so the account command hashes that form. That the MD5 covers only the typed password is not verified by a capture; the Login part (issue 41) and the capture checkpoint confirm it.

## Login results

`check_login` checks in the original's order (D01 section 3.2): unknown account, wrong password, blocked, not login-able. A database failure gives `{:error, :database}` from `check_login/2` and `create_account/2`, with one `:error` log line that names the operation and the exception and never the account name or the password. The Login part maps unknown and wrong password to client code 0x45, blocked to 0x47, not login-able to 0x48.

Fields of D01 section 3.2 not carried over: `bIsDelete`, `nAuthID` / `tUserAuth` (see the next section), login by e-mail, timed blocks (`tUserBlock`, `usp_User_chkBlock`), the EGPal and merge additions.

## Blocked and login-able

The two flags are two separate outputs of the original account check and reach the 2016 client as two different codes. Source: `docs/pseudocode/db/D01-account.md` section 3.2 and `docs/pseudocode/login-server.md` section 5.1; the table and column names are from the database backups (*db-backup*).

| | `blocked` | `login_able` |
|---|---|---|
| Original source | `tUser.bIsBlock`, one bit per account | `tUserAuth.bIsLoginAble`, one value per group; the account holds the group in `tUser.nAuthID` |
| Field of `0x0C5C` | `nBlock != 0` refuses | `bLoginAble != 1` refuses |
| `check_login` result | `{:error, :blocked}` | `{:error, :not_login_able}` |
| Client code and text | 0x47 "The ID has been blocked." | 0x48 "The World Servers are down for maintenance." |
| Purpose | ban one account | let only some groups in, for example staff during maintenance or testers in a closed beta |

Differences from the original:

- There are no groups here. `login_able` is a column of the account, so closing the server to all players means setting it on each account. A later change may add groups or a server-wide switch ([#57](https://github.com/wbpascal/pinata/issues/57)); the two results of `check_login` stay the same either way.
- A block here has no end date. The original cleared `bIsBlock` when the last timed block in `tUserBlock` had expired.

## Tests

`mix test` runs with `--no-start` (alias in `mix.exs`); `test/test_helper.exs` picks the database (`DATABASE_URL`, else a fresh SQLite file in `tmp/`) and then starts the application. CI runs the suite on both adapters. `:extra_migration_paths` in the application environment adds migration directories; only a test uses it, to create a pending migration.

## Adding an operation or a migration

An operation is a function in `Persistence` with a `@spec` and one `repo.transact` of guarded statements; follow the portability rules in [`AGENTS.md`](../../AGENTS.md). An operation that changes stored state writes its game log row last in that transaction ("Game log" above, [ADR 0014](../adr/0014-the-game-log-is-a-table-written-in-the-transaction-of-the-action.md)). A migration is a new file in `priv/repo/migrations/` with a `change/0`, or `up/0` (and a `down/0` that raises) when it copies data; PostgreSQL nodes refuse to start until `Persistence.Release.migrate()` ran it.
