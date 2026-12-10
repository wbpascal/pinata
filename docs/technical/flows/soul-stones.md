# Flow: soul stones

How a character opens the soul stone window, buys HP and SP soul stones and uses them (`Zone.Handler`, `Zone.Flow`,
`Zone.SoulStone`, `Zone.NpcMenu`, `Zone.Items`, `Zone.Presence`, `Zone.MapInstance`, `Zone.Player`,
`GameData.ClassParam`, `GameData.FieldList`, `Persistence.buy_soul_stones/3`, `Persistence.use_soul_stone/3`).
Sources: Z04 §13, Z30 §3, Z12 §3.4, Z05 §2.4; capture-validation §9.6, §20.3, §26.5, §27.8, §29.5.

`Zone.SoulStone` is the flow module ([`../flow-modules.md`](../flow-modules.md), tag `:soul_stone`) and the first
item flow: it writes the cen and the two soul stone counters of the item state (`Zone.Items`: `cen`, `hp_stones`,
`sp_stones`), no item instance. It owns the state field `stone_timers` of `Zone.Handler` (one timer per kind) and
sets the open NPC only through `Zone.NpcMenu.opened/4` and `Zone.NpcMenu.result/2`. Heal, stock limit and price of
one stone come from the class level table `GameData.ClassParam` (`SoulHP`, `MAXSoulHP`, `PriceHPStone`, `SoulSP`,
`MAXSoulSP`, `PriceSPStone`) of the character's class and level. The maxima that a heal reaches are `max_hp` and
`max_sp` of `Zone.Player`: the HP and SP of the character at its arrival on the map, the values the map entry sends
([`map-entry.md`](map-entry.md)), until milestone 4 computes real ones.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection (Zone.SoulStone)
    participant M as Map instance
    participant P as Persistence
    participant B as Second client
    C->>Z: 0x200A Julia, 0x201C, 0x201D {1}
    Note over Z: Zone.NpcMenu hands the Merchant SoulStone row to Zone.SoulStone.click/3
    Z->>M: player(handle)
    M-->>Z: the live player (class, level)
    Z->>C: 0x3C05 {hp recover, max, price, sp recover, max, price}
    Note over Z: npc = open (Julia, :soul_stone, position)
    C->>Z: 0x5001 {number}
    Z->>M: player(handle)
    M-->>Z: the live player
    Note over Z: checks: merchant open in range, level row, limit, cen
    alt refused
        Z->>C: 0x5005 {0x741 / 0x742 / 0x743}
    else
        Z->>P: buy_soul_stones(owner, :hp, number, price, expected cen and stones)
        P-->>Z: :ok (update and game log row soul_stones_bought in one transaction)
        Z->>C: 0x1033 {cen}, 0x5003 {total}, 0x3004 {0x201}
    end
    C->>Z: 0x5007
    Z->>M: player(handle)
    M-->>Z: the live player
    Note over Z: checks: map flags, HP above 0, below the max, level row; then the timing
    alt refused
        Z->>C: 0x5006
    else 7 s or more after the last use
        Z->>P: use_soul_stone(owner, :hp, expected stones)
        P-->>Z: :ok (update and game log row soul_stone_used)
        Z->>M: action {:soul_stone, :hp, heal}
        alt the map instance is dead, or does not answer in 5 s
            Note over Z: close, one warning line (map instance lost / map instance did not answer), nothing sent
            Note over Z, P: the stone stays spent, the row soul_stone_used stays
        else
            M->>B: 0x500B {handle of the user}
            M->>Z: 0x240E {hp, order}
            Z->>C: 0x5008, 0x240E {hp, order}
        end
    else 5 s to 7 s after the last use
        Note over Z: queued: Clock.send_after(self, {:timer, {:soul_stone, :hp}}, rest)
        Z-->>Z: {:timer, {:soul_stone, :hp}} at 7 s
        Z->>M: player(handle)
        M-->>Z: the live player
        Note over Z: every check again (Z30-B2 fixed); a failing one: nothing sent, nothing spent
        Z->>P: use_soul_stone
        Z->>M: action {:soul_stone, :hp, heal}
        Z->>C: 0x5008, 0x240E
    else earlier than 5 s, already queued, no stone
        Note over Z: nothing sent
    end
```

## The window

A click on a `Merchant` `SoulStone` row (Healer Julia, `RouSoulMctJulia`) runs, after the NPC menu, the hand-over
`Zone.SoulStone.click/3`: the connection reads the live player and sends `0x3C05` with the row of its class and level.
The NPC becomes the open NPC with role `:soul_stone`; the range rules of the open NPC hold
([`npc-menu.md`](npc-menu.md)). Without a level row nothing is sent and the open NPC stays cleared.

## Purchase

`0x5001` (HP) / `0x5002` (SP) `{u16 number}` in step `:in_world`. Checks in this order:

| Check | Refusal | Line (`debug` unless named) |
|---|---|---|
| `number` is above 0 | nothing sent | `info` `soul stone purchase ignored: number 0` |
| a soul stone merchant is the open NPC | `0x5005 {0x741}` | `soul stone purchase refused: no soul stone merchant is open` |
| the player stands within 1,000 units of where it opened | `0x5005 {0x741}`, the open NPC cleared | `open NPC closed: out of range` |
| the level row exists | `0x5005 {0x741}` | `soul stone purchase refused: no level row` |
| stones held + `number` ≤ `MAXSoulHP` / `MAXSoulSP` | `0x5005 {0x742}` | `soul stone purchase refused: over the limit of <limit>` |
| cen ≥ `number` × price | `0x5005 {0x743}` | `soul stone purchase refused: <price> cen needed` |

Then `Persistence.buy_soul_stones/3` writes, in one transaction, the cen and the counter (guarded on the stored
values the item state holds) and the game log row `soul_stones_bought`. Success answers `0x1033 {cen}`,
`0x5003` / `0x5004 {total}`, `0x3004 {0x201}` (capture-validation §29.5) and updates the item state. A database
failure answers `0x3004 {0x206}` with the `error` line `soul stone purchase failed: character <id>, database failure`
and the connection stays open (Z05 §2.4); stored values that differ close the connection with the `error` line
`soul stone purchase failed: character <id>, the stored cen or soul stones differ` (ADR 0015).

## Use

`0x5007` (HP) / `0x5009` (SP), empty, in step `:in_world`. Checks in this order; each failure answers `0x5006` with the
`debug` line `soul stone use refused: <reason>`:

| Check | Reason |
|---|---|
| the player is on its map instance | `not on the map` |
| `FieldList.CanStone` of the map is 1 | `the map forbids soul stones` |
| `FieldList.CanItem` of the map is 1 | `the map forbids items` |
| HP above 0 (also for an SP stone) | `dead` |
| HP below `max_hp` (SP below `max_sp`) | `HP is full` / `SP is full` |
| the level row exists | `no level row` |

Then the timing of the kind (`Clock.monotonic_time(:millisecond)`; the original's `StoneTick = now + 70` and
`StoneReservationTick = now + 50`, ticks of 100 ms):

| When | Effect | Line (`debug`) |
|---|---|---|
| no stone of the kind | nothing sent | `soul stone use dropped: no HP stone` / `no SP stone` |
| no use yet, or 7 s or more after the last use | spent at once | |
| 5 s to 7 s after the last use, nothing queued | queued: a timer `{:timer, {:soul_stone, kind}}` through `Clock.send_after/3` fires it at 7 s | `soul stone use queued: HP, <ms> ms` |
| 5 s to 7 s, a use already queued | nothing sent | `soul stone use dropped: already queued` |
| earlier than 5 s | nothing sent | `soul stone use dropped: in cooldown` |

The HP and SP timers are independent. They live in the connection state, end with the connection and survive a
`0x1809` on the same connection; a timer that fires outside the world ends the queued use without effect.

When a queued use fires, every check above is made again; a failure sends nothing and spends nothing (`debug`
`queued soul stone use dropped: <reason>`).

Spending: `Persistence.use_soul_stone/3` writes the counter (guarded on the stored count) and the game log row
`soul_stone_used`; then the map instance heals the player (`Zone.MapInstance.action/3` with
`{:soul_stone, kind, heal}`, mailbox mode) up to its maximum and stores the new HP or SP. The user gets `0x5008` /
`0x500A` and `0x240E {hp, order}` / `0x240F {sp}`; the players in sight get `0x500B` / `0x500C {handle of the user}`,
the user does not (capture-validation §27.8). A failed write closes the connection with the `error` line
`soul stone use failed: character <id>, database failure` or `…, the stored soul stones differ`; nothing is healed.

A map instance found dead closes the connection with `map instance lost`, one that does not answer in 5 s with
`map instance did not answer` (`Zone.Handler`, one `warning` line, nothing sent). When this happens at the heal,
after the write, **the stone stays spent** and its game log row `soul_stone_used` stays; this holds for a use at
once and for a queued use that fires. A dead map instance lost the live player anyway; a silent one has the heal
in its mailbox and heals the player (and sends `0x500B` / `0x500C` to the players in sight) when it runs again.
The order and its reasons are those of item use ([`item-use.md`](item-use.md), "A map instance that fails after the
write"; issue 237). The original spends the stone and heals in memory in one step (`sp_HPStoneUse`, Z04 §13.2) and
has no such gap.

## Differences from the original

- **Z30-B2 fixed**: a queued use is checked again when it fires; with full HP or SP, a dead character or no stone
  nothing happens and no stone is spent. The original spent the stone without a check.
- `0x240E` / `0x240F` go out in the same answer as `0x5008` / `0x500A`, not one tick later; the HP change counter of
  `0x240E` is the rebuild's own (`Zone.Player.hp_order`: 1 at the arrival, one more per heal), not the original's
  absolute value (milestone 4).
- The game log rows `soul_stones_bought` and `soul_stone_used` are the rebuild's; the original writes none.
- The modes of the original (mode masks 0x46 / 0x56) are not built: `0x741` means only "no soul stone merchant open
  in range".
- A failed purchase write answers `0x3004 {0x206}`; a mismatch and a failed use write close the connection
  (ADR 0015).

## Not built

The premium factors of limit and heal (fixed at 1,000 ‰), power and guard stones, the `0x2402` of a targeted player,
the party HP bar, real maximum HP and SP (milestone 4).
