# Flow: auto-arrange

How the client sorts its inventory (box 9): `0x304A NC_ITEM_AUTO_ARRANGE_INVEN_REQ` (empty), answered by `0x304B
NC_ITEM_AUTO_ARRANGE_INVEN_ACK {error}` and the packets of the steps (`Zone.Handler`, `Zone.Flow`, `Zone.Arrange`,
`Zone.ItemMove`, `Zone.Items`, `Persistence`). Sources: Z31 §11.5 (`so_ply_ArrangeInven` @ FUN_00563500) and §4.9
(`sp_ArrangeInven_nClassifyGrade` @ FUN_00560df0), capture-validation §30.2 and §30.3 (scenario 55, transcript 53),
issues 172 and 189.

`Zone.Arrange` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:arrange`) and owns the state fields
`items` (`Zone.Items`) and `arranged_at` (the stamp of the last request that passed the cooldown check, monotonic
milliseconds, `:none` on a new connection). `Zone.Arrange.packet/2` hands the item state, whether a server menu is
open and the stamp to `perform/1`. `perform/1` reads the live player from the map instance, makes the three checks,
simulates the run in memory (`Zone.Arrange.run/2`; every step is one ordinary move of
[`item-move.md`](item-move.md): `Zone.ItemMove.operation/3` chooses it, `Zone.ItemMove.change/2` applies it) and
makes the one `Persistence` call (`arrange_items/3`, one transaction). `result/2` replaces the item state and sends
the packets. The tag is in `@map_call_tags` of `Zone.Handler`.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant M as Map instance
    participant P as Persistence (database)
    C->>Z: 0x304A
    alt step :loading
        Z->>C: 0x304B {0x30AA}
        Note over Z: one debug line, nothing written
    else in the world
        Z->>M: Zone.Presence.current (the live player)
        M-->>Z: the player
        alt dead, or a server menu is open
            Z->>C: 0x304B {0x30AA}
        else less than 5 s after the last request
            Z->>C: 0x304B {0x30A9}
        else checks passed (the stamp is set)
            Note over Z: run in memory: at most 192 steps
            alt sorted
                Z->>C: 0x304B {0x30A8}
                Note over Z: no transaction
            else steps
                Z->>P: arrange_items(owner, changed rows, log rows)
                Note over P: one transaction: delete, lots, park, final slots, game log rows
                P-->>Z: :ok
                Z->>C: 0x304B {0x30A8}
                loop per step
                    Z->>C: 0x3001 {source cell}
                    Z->>C: 0x3001 {target cell}
                    Z->>C: 0x300C {0x241}
                end
                opt a step that Zone.ItemMove refuses
                    Z->>C: 0x300C {code}
                end
            end
        end
    end
    alt the transaction fails (the stored items differ, or a database failure)
        P-->>Z: {:error, :mismatch | :database}
        Note over Z: close, one error line "auto-arrange failed: character <id>, …"; nothing sent
    end
```

## The sort key

Smallest first, one 64-bit number per cell (`Zone.Arrange.key/1`):

| Bits | Part | Source |
|---|---|---|
| 56..63 | `ItemSortOrder`: the 0-based position of the item's `ItemSort_Index` in `ItemSort.shn`; `0xFF` without a row (only with `data.strict_references = false`) | `GameData.item_sort_order/1` |
| 48..55 | the grade rank of `ItemInfo.ItemGradeType` | below |
| 32..47 | `bnot(DemandLv)` over 16 bits: a higher level comes first | `ItemInfo.DemandLv` |
| 16..31 | `0xFFFF` | |
| 0..15 | the item ID | |

Grade rank (`sp_ArrangeInven_nClassifyGrade`):

| `ItemGradeType` | 0 normal | 1 named | 2 rare | 3 unique | 4 charge | 5 set | 6 legendary | 7 mythic | other |
|---|---|---|---|---|---|---|---|---|---|
| rank | 7 | 6 | 5 | 3 | 0 | 4 | 2 | 1 | `0xFF` |

An empty cell, an unknown or unreadable occupant and an item whose game data fails get `0xFFFFFFFFFFFFFFFF`: they
come last. Example: item 3500 (`IS_POTION01` is group 3, normal, level 1) has the key `0x0307FFFEFFFF0DAC`.

## The step rule

Only the 48 usable cells take part. `Zone.Arrange.next/1` is one pass of the original's selection sort that stops at
its first move:

```
for i in 0..46:
    best = i
    for j in i+1..47:
        if key[j] < key[best]: best = j
        if key[j] == key[best] and room?(i): best = j     # the last equal cell wins, also when best is not i
    if best != i: return move(best -> i)
return sorted
room?(i) = cell i is a stack below MaxLot (MaxLot of Zone.ItemMove)
```

The move is `Zone.ItemMove.operation/3` from cell `best` to cell `i`: a move to an empty cell, an exchange, a merge, or
a split-and-merge when the sum is over `MaxLot`. `Zone.Arrange.run/2` repeats the pass on the item state after each
step. Stacks over `MaxLot` are left as they are.

The budget is 192 steps per request (`Zone.Arrange.budget/0`, the original's `sp_ArrangeInvenCnt`, decremented before
each step). With 48 cells a consistent inventory needs at most 47 placements, 47 merges and 47 split-and-merges, so
the end is reached only through `run/2` with a small budget in the tests; the next request continues the sort.

A step that `operation/3` refuses (a dangling `BT_Inx` with `data.strict_references = false`, or an unknown or
unreadable occupant in the target cell) ends the run, as in the original: the steps before it are written and sent,
then `0x300C {code}` with its code (`0x24A`) and one `debug` line. `0x30AB` is never sent.

## Checks and codes

In this order; each answers `0x304B`, writes one `debug` line (`auto-arrange refused: character <id>, <text>`) and keeps
the connection open.

| Check | Code | Text |
|---|---|---|
| step `:loading` (before `0x1803`) | `0x30AA` | `not in the world` |
| the character is dead (`hp == 0` of the live player) | `0x30AA` | `dead` |
| a server menu is open (`menu` of the connection: a gate or item menu) | `0x30AA` | `a server menu is open` |
| less than 5 s after the last request that passed this check | `0x30A9` | `less than 5 s after the last request` |

`0x30A9` is the original's code (Z31-B29 kept, issue 172); the 2016 client has no text for it and shows "An
unidentified error code has occurred.: 12457". The cooldown is `now - arranged_at < 5000` ms with
`Clock.monotonic_time(:millisecond)`; exactly 5,000 ms passes, and so does a first request. The stamp is set when a
request passes this check, also when the inventory is sorted, the budget ends or a step is refused; a refusal leaves it
unchanged. It is never cleared. An open shop or NPC dialog does not refuse. Absent: the item locks (`0x30AB`), the
`0x30AC` refusals (trade, buy-wait, mover upgrade), the account storage, the GM command `ac_ArrangeInven`.

## What is written

A sorted inventory writes nothing. Otherwise `Persistence.arrange_items/3` writes the final state of every changed
row in one transaction, the rows in ascending key order ([`../persistence.md`](../persistence.md), "Item moves"):

1. per row: a merged-away row is deleted; a row that keeps its slot gets its final lot; a row that changes its slot is
   parked in box 63 under its own slot (the check of `slot` does not allow other negative slots; box 63 holds no item);
2. per parked row: it moves to its final slot in box 9 and gets its final lot.

The game log rows are those the steps would write as manual moves, in step order: `item_merged` for a merge (`item_key`
the source, `count` its lot, `details` `{"into_key": key}`) and `item_lot_moved` for a split-and-merge (`count` the
moved lot). Moves and exchanges write none, and the arrange itself writes no row.

## Packets

After the commit: `0x304B {0x30A8}`, then per step `0x3001` (source cell), `0x3001` (target cell), `0x300C {0x241}`,
as for a manual move. The item state is replaced by folding `Zone.ItemMove.change/2` over the steps, so it equals the
state a fresh `Zone.Items.load/3` returns.

## Log lines

| Level | Line | When |
|---|---|---|
| `debug` | `auto-arrange refused: character <id>, <text>` | a check refuses |
| `debug` | `auto-arrange stopped after 192 steps: character <id>` | the budget ended |
| `debug` | `auto-arrange stopped: character <id>, the move from slot <a> to slot <b> was refused, <text>` | a step is refused |
| `debug` | `auto-arrange dropped: character <id> is not on the map` | the player is not on the map |
| `error` | `auto-arrange failed: character <id>, the stored items differ from the item state` / `database failure` | the write fails: the connection closes, nothing is sent |

## Tests

`test/zone/arrange_test.exs` (the flow without sockets: scenario 55 step for step, the key parts, a merge over `MaxLot`,
three part stacks, the last-equal pick, the budget and its continuation, every check, a refused step, the failures)
and `test/arrange_test.exs` (over sockets: scenario 55 with the bytes of transcript 53, lines 732 to 747, 839 and 850,
and the refusal with a server menu open). The replay of scenario 53 (`test/replay/milestone3_test.exs`) plays the four
presses of the capture as well.
`test/persistence/item_moves_test.exs` and `test/persistence/game_log_test.exs` test `arrange_items/3`.
