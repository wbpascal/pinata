# The game log is a table written in the transaction of the action

The game log is one table, `game_log`, in the one database (ADR 0004). Each `Persistence` operation that changes stored state inserts its own row inside its own `Repo.transact`, through one writer function (`Persistence.GameLog.write/4`); a failed insert rolls the action back. The event types are a closed set of our own, stored as text, added per issue. The setting `game_log.enabled` (default `true` in single-node and multi-node mode) switches the writing off. The server never deletes rows: the administrator deletes old rows with one SQL statement.

We chose this because a game log is read when something went wrong (a lost item, a disputed trade), and then it must agree with the state: a row exists exactly when its action was committed. The alternatives were a log file per day (rejected: lines can be lost in a crash after the commit, or written for an action that was rolled back, so the log and the state can disagree), telemetry events only (rejected: spans are sampled and the export may be off, so the record is incomplete by design), and the original's game log (rejected as a layout: 144 `NC_LOG_GAME_*` types written through the generic columns of `p_GameLog_Add_TypeL`, knowledge doc D06). No client sees the game log, so byte compatibility does not apply; the original's list of types serves only as a checklist of what to cover.

## Consequences

- The game log and the state cannot disagree: the row and the action commit or roll back together.
- A failure of the game log insert fails the action with the result of any database failure (`{:error, :database}` and an `error` line of the server log).
- Handlers pass no event: the operation writes its row, so a new caller of an operation cannot forget it.
- One test per operation asserts its row, column by column.
- The table layout is a documented interface (`docs/user/operation.md`, "Game log"): administrators query it with SQL. A change to it gets a changelog line.
- The table has no foreign keys: a row outlives its character and its account.
- The table grows until the administrator deletes rows. A retention setting (`game_log.keep_days`) can come later without a schema change.
- Every write transaction that logs is one insert longer.
