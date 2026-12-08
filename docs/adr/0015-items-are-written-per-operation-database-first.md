# Items are written per operation, database first

Only the inventory, the equipment and the account storage are stored: one row per item instance in `item_instances`, keyed by an item key that the database issues and never reuses. A drop and a sale delete the row; the instance lives on in memory with its key and its attributes, and a pick-up or a buy-back inserts it again under the same key. A server stop destroys what lies on the ground or in a buy-back list. Instances have no soft delete: the game log row (ADR 0014) and `&makeitem` restore one.

Each item operation is written database first. The handler checks the request against the state in memory, calls one `Persistence` function synchronously, and only on `:ok` changes memory and sends its packets. There is no lock index and no busy flag: the call blocks the connection, so no second request of the same player runs meanwhile. Both ITEMDB styles of the original (Z05) become this one form. The statements are guarded by the item key, the owner, the box, the slot and the lot, and a change of cen by the expected balance; a count of 0 or a database failure closes the connection with one `error` line (the original's `0x684`). A refusal by the rules is decided from memory and never reaches the database. The game log row is written in the same transaction (ADR 0014).

Items and cen are written only by their operations, never by the periodic save, and are read from the database at every map login, so they cross a map change without a hand-over.

We chose this because an item is the thing players lose or duplicate when memory and database disagree. The alternatives were saving items with the periodic save (rejected: a crash between two saves loses an item that was picked up, or duplicates one that was traded), memory first with a later write (rejected: memory and database can disagree, and a failed write has no request left to refuse), and the original's lock index per item (rejected: a blocking call per connection already gives each player one item action at a time, and the guards of each statement catch every other disagreement).

## Consequences

- One transaction per item action; its statements and its game log row commit or roll back together.
- A crash never loses a committed item and never keeps an uncommitted one: memory changes only after the commit.
- The item key is never reused: SQLite gets `AUTOINCREMENT`, a PostgreSQL sequence never repeats a value.
- `Persistence.ItemOperation` is the one place that runs the statements of an item operation (`docs/technical/persistence.md`, "Item operations"); every operation names its own game log type.
- What lies on the ground or in a buy-back list is gone after a server stop.
- A count of 0 is not a refusal but a disagreement between memory and database: the connection closes.
