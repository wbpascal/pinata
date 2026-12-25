# Flow: items the server removes (expiry and KQ items)

How the server removes item instances although no player asked for it: the per-minute check of the end time (`expires_at`)
and the KQ items after every `0x1803` (`Zone.Handler`, `Zone.Flow`, `Zone.Removal`, `Zone.Items`, `Zone.Presence`,
`Zone.MapInstance`, `Persistence`, `Clock`). Decided in issues 164 (points 8 and 9), 173 ("KQ items") and 166
(point 9); sources: `sp_ChargedItemLimitCheck` @ FUN_00451530 (Z24 §6, Z09 §2.4), `sp_RemoveKQItem`
@ FUN_0050f8c0 (Z16 §2.6), capture-validation §21.2 and §29.2.

`Zone.Removal` is a flow module ([`../flow-modules.md`](../flow-modules.md), tag `:removal`) that the server starts: it
has no `packet/2`, its pure entries are `login_complete/1` and `timer/1`. They hand the request with the item state to
`Zone.Removal.perform/1`, which makes the one `Persistence` call (`Persistence.remove_items/3`, one transaction) and
gives the map instance the new equipment look for a worn piece (`Zone.Presence.equip/3`). `Zone.Removal.result/2`
replaces the item state and sends the packets. The state fields it changes are `items` and `expiry_timer?`. The tag is
in `@map_call_tags` of `Zone.Handler`.

```mermaid
sequenceDiagram
    participant C as Client
    participant Z as Zone connection
    participant P as Persistence (database)
    participant M as Map instance
    participant O as Other clients in sight
    C->>Z: 0x1803
    Z->>M: login_complete
    M-->>Z: the burst
    Z->>C: the burst
    Note over Z: login_complete/1: arm the timer if it is not running, kq(items)
    Z->>P: remove_items(:kq, instances)
    Note over P: one transaction, one kq_item_removed row per instance
    P-->>Z: :ok
    opt a worn piece
        Z->>M: equipment(handle, look, changes)
        M->>O: 0x1C04 {slot}
        M-->>Z: :ok
    end
    Z->>C: 0x3001 per cell of box 9, 0x3002 per worn piece (item 0xFFFF)
    loop every 60 s ({:timer, :expiry}, Clock.send_after/3)
        Note over Z: timer/1: in the world, else the chain ends
        Z->>P: remove_items(:expired, expired(items, now))
        Note over P: one transaction, one item_expired row per instance
        P-->>Z: :ok
        opt a worn piece
            Z->>M: equipment(handle, look, changes)
            M->>O: 0x1C04 {slot}
        end
        Z->>C: 0x3001 (boxes 9 and 6), 0x3002 (box 8)
    end
    alt the transaction fails
        P-->>Z: {:error, :mismatch | :database}
        Note over Z: close, one error line; nothing sent
    end
    alt the map instance is gone after the write
        M--xZ: dead or silent
        Note over Z: close, "map instance lost" / "map instance did not answer"; the removal is stored
    end
```

## Timer

One timer chain per connection, held by the state field `expiry_timer?`. The first `0x1803` arms it
(`Clock.send_after(self(), {:timer, :expiry}, 60_000)`), so the first check comes 60 s after the map has loaded and
never in the entry burst. Every check that runs arms the next one first, also when its removal then fails. A timer
message that arrives while the connection is not `:in_world` (a `0x1809` in progress, `:left`) runs no check and sets
`expiry_timer?: false`; the next `0x1803` arms the timer again. After a `0x1809` on the same connection the running
timer continues, so the first check on the new map comes within 60 s. The auto-save timer is separate.

## What is checked

- **Expire:** the instances of box 9, then box 8, then box 6 (only while the account storage is open: its cells are in
  the item state), each box in slot order. An instance is expired as in the original (`sp_ChargedItemLimitCheck`):
  the end times are compared by the minute and the end must be strictly earlier,
  `floor(expires_at / 60) < floor(now / 60)` with `now = Clock.system_time(:second)`. An instance without an end time
  (`expires_at` nil: "never", "not started") never expires.
- **KQ items:** the instances of box 9, then box 8, whose `ItemInfoServer.KQItem` is not 0. Every map counts as a map
  that is not a Kingdom Quest map until milestone 10. The account storage is not walked.
- An occupant that is `:unknown` or `:invalid` (`Zone.Items`) is never checked and never removed.
- Removing nothing touches neither the database nor the map instance.

## Packets

For each removed instance, in the order box 9, box 8, box 6:

| Box | Packet | Example |
|---|---|---|
| 9 and 6 | `0x3001 NC_ITEM_CELLCHANGE_CMD {exchange, location, item 0xFFFF}`, the cell names itself as the other cell | `01 30 1b 24 1b 24 ff ff` (capture-validation §21.2, `26_11_15_21c_expired-item`), `01 30 00 24 00 24 ff ff` (§29.2, `26_12_04_53`) |
| 8 | `0x3002 NC_ITEM_EQUIPCHANGE_CMD {exchange, slot, item 0xFFFF}` (Z05 §1.5 gives the layout) | `02 30 15 20 15 ff ff` for slot 21; captured: `08 20 08 ff ff`, `19 20 19 ff ff` (`26_11_15_idle_in_world`, lines 165 and 166) |

A worn piece also gives the map instance the new equipment look; it sends `0x1C04 {handle, slot}` to the players in
sight. No client text.

## Game log

One row per removed instance, written in the transaction of the delete, no `map`: `item_expired` with the details
`box`, `slot` and `expires_at` (ISO 8601 UTC), `kq_item_removed` with `box` and `slot`. Both carry `account_id`,
`character_id` (the character of the connection, also for box 6), `item_key`, `item_id` and `count` (the lot).

## Server log

| Level | Line |
|---|---|
| `debug` | `items expired: character <id>, <n> item instances` |
| `debug` | `KQ items removed: character <id>, <n> item instances` |
| `error` | `connection closed: item expiry failed: character <id>, the stored items differ from the item state` |
| `error` | `connection closed: item expiry failed: character <id>, database failure` |
| `error` | `connection closed: KQ item removal failed: character <id>, the stored items differ from the item state` |
| `error` | `connection closed: KQ item removal failed: character <id>, database failure` |
| `warning` | `connection closed: map instance lost`, `connection closed: map instance did not answer` (after the write) |

## Decisions

- One transaction per check and one per KQ removal, all rows in ascending key order, one log row each.
- A mismatch or a database failure closes the connection and sends nothing (the item-flow rule); a player that is
  not on the map after the write counts as done.
- The layout of the `0x3002` of a worn piece is confirmed by the capture `26_11_15_idle_in_world` (lines 165 and 166, `082008ffff` and `192019ffff`): the exchange field names the slot itself, as in the inventory case.
- Until its check an expired instance stays usable and wearable (kept from the original).

## Not built

The original runs the check at the minute change of the WorldManager and writes no game log row. A mount in use is not
exempt (no riding yet, milestone 9). The mini-house bag (box 12) and the action-item box are not loaded. A closed
account storage, a character that is not in the world, the buy-back list and ground items are not checked.
`sp_KQItemDrop` and the KQ maps wait for milestone 10.

## Tests

`test/zone/removal_test.exs` (flow tests through `TestFlow`), `test/item_removal_test.exs` (sockets, the test clock),
`test/persistence/game_log_test.exs` (`remove_items/3`). The replay of scenario 21c (`test/replay/milestone3_test.exs`)
plays the expiry of the captured boots to the transcript's end; the first check is moved 5.1 s earlier by the replay
option `timer_offsets:`, so only its order is compared (`docs/technical/testing.md`, "Clock"). The replay of
`26_11_15_idle_in_world` (`test/replay/milestone2_test.exs`) compares the `0x3002` of the two worn pieces the same way
(19.7 s earlier). The replay of scenario 53 plays the removal of the two KQ potions at the map login.
