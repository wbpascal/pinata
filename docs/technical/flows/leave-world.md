# Flow: leave the world

How a character in the world is saved and removed from its map instance (`Zone.Handler`, `Zone.MapInstance`,
`Persistence.save_character/4`, `Cluster.Sessions.leave_world/1`, `Cluster.Sessions.take_over/1`,
`WorldManager.Handler`). There is one leave path in the Zone connection: remove the player from the map instance,
then save it. Whatever ends the stay runs it, except a crashed map process (nothing to remove, nothing saved; the
connection writes the game log row `world_lost`) and a killed Zone connection process (it cannot run code; the map instance removes the player on its `:DOWN`).

```mermaid
sequenceDiagram
    participant C as Client
    participant M as WorldManager connection (session)
    participant Z as Zone connection
    participant I as Map instance
    participant P as Persistence
    participant L as Login connection (second login)
    alt 0x0C18 {1}: back to the character list
        C->>M: 0x0C18 {1}
        M->>Z: leave_world (call, 5 s)
        Z->>I: leave(handle)
        I-->>Z: the player as it was on the map
        Z->>P: save_character(world, id, map/x/y/hp/sp, {:leave, minutes})
        Z-->>M: :ok (after the save); Z stays open in step :left
        Note over M: zone :none, a new 0x1001 is accepted
        C->>M: 0x0C1F
        M->>C: 0x0C14 character list
        C->>Z: close (1 s later)
    else the session ends (0x0C18 {0}, lost socket, replaced)
        Note over M: process ends
        M-->>Z: :DOWN (or session_replaced)
        Z->>I: leave(handle)
        Z->>P: save_character(..., {:leave, minutes})
        Note over Z: connection closed: session ended / session replaced
    else the Zone socket closes
        C->>Z: close
        Z->>I: leave(handle)
        Z->>P: save_character(..., {:leave, minutes})
        Z-->>M: :DOWN, zone :none; the session stays open
    else a second login of the account
        C->>L: 0x0C04 (or 0x0C37, 0x0C0F at WorldManager)
        L->>M: session_replaced (monitored)
        L->>Z: session_replaced (monitored)
        M->>C: 0x0C17 {0x683}, close
        Z->>I: leave(handle)
        Z->>P: save_character(..., {:leave, minutes})
        Z-->>L: :DOWN
        M-->>L: :DOWN
        L->>C: login answer (after both ended; 5 s at most, then 0x0C09 {0x45} or 0x0C15 {0x46})
    else the map instance stops in order (shutdown)
        I->>Z: map_stopped (the player)
        Note over I: ends
        Z->>P: save_character(snapshot, {:leave, minutes})
        Note over Z: connection closed: map instance stopped
    else the map process crashes
        I-->>Z: :DOWN
        Note over Z: connection closed: map instance lost (warning), nothing saved, world_lost
        Note over I: started again empty by Zone.MapSupervisor
    else the map instance does not answer a request in 5 s
        Note over Z: connection closed: map instance did not answer (warning)
        Z->>I: leave(handle)
        Z->>P: save_character(..., {:leave, minutes})
        Note over Z: no answer to the leave in 5 s either: save at leave failed (error), nothing saved, world_lost
        Note over Z: the request was the removal of a map change: Z saves the leave itself, writes left the world, then the close; no second leave(handle)
    end
```

A map instance stopped in order sends the snapshot of the player; the connection saves it (`Zone.Presence.leave_stopped/2`)
before it closes, so `left the world: ...` comes before `connection closed: map instance stopped`. A map instance
that is lost (the `:DOWN`, or any request of the connection that finds it dead, `Zone.Presence`) closes the
connection with one `warning` line, saves nothing and writes the game log row `world_lost` (`map_lost`; the
connection keeps its presence in `lost` for `Zone.Handler.terminate/1`); a leave that finds it dead writes
`save at leave failed: character <id>, map instance lost` and the row `world_lost` (`map_lost`) and goes on as after
any failed save at a leave. A leave that finds the player gone from the map writes `world_lost` (`not_on_map`).

A map instance that is alive but does not answer a request of the connection in 5 s (`{:error, :map_timeout}`)
closes the connection with `connection closed: map instance did not answer` (`warning`). The connection keeps its
presence, so the leave on the way out (`Zone.Presence.leave/1`, 5 s at most) removes the player and saves it if the
map instance answers that call (`left the world: ...`). A leave that gets no answer in 5 s, whether on the way out
or for `0x0C18 {1}`, writes `save at leave failed: character <id>, map instance did not answer` and the game log row
`world_lost` (`map_timeout`) and saves nothing; it is not tried again: the removal stays in the map instance's mailbox, and the map instance's monitor of the
connection removes the player when the connection ends.

The removal of a map change is the exception (`{:error, {:removal_timeout, outcome}}`, `Zone.Presence`): the queued
removal runs before any later call, so a leave on the way out would find the player gone. A map change to another map
instance of the same node (`0x1809`, `hand_over/4`) whose removal from the old instance gets no answer in 5 s takes
the player out of the target again; the connection saves the leave itself from the player it fetched before the
change (`{:leave, minutes}`: old map and position, play minutes, logout time, `world_left` row), writes
`left the world: ...` (or `save at leave failed: ..., character not found` / `database failure`), then closes with
`map instance did not answer` and asks the map instance nothing more. A map change with a reconnect (`0x180A`,
`depart/2`) whose removal gets no answer has made its `{:map_change, minutes}` save already; the connection adds the
leave (`{:leave, 0}`: the `world_left` row with `play_minutes` 0, the logout time again), writes the same lines and
closes; no reservation is made and no `0x19C1` or `0x180A` is sent. In both cases the queued removal runs when the
map instance answers again (or its monitor of the connection removes the player), and nothing is lost; the limit of
issue 176 applies (the saved player is the one fetched before the change).

A Zone part stopped in order (`Zone.Supervisor` terminated, a node stop) stops its listener first: each Zone
connection writes `connection closed: listener stopped` and runs the leave path while its map instance still runs.

## Rules

- **What is saved.** `login_map`, `login_x`, `login_y`, `hp`, `sp` from the player on the map, and `kq_date` (the
  time of the save, as the original's `p_Char_SaveLocation`; the character list shows it). A leave also adds the
  whole minutes since the accepted map entry to `play_minutes` and sets `logout_at`. One `update_all` of these
  columns ([`persistence.md`](../persistence.md), "Save"). The save of a leave also writes the game log row
  `world_left` in the same transaction; the auto-save writes none.
- **Auto-save.** From `0x1803` on, the Zone connection saves its player every 10 minutes (a real timer,
  `Process.send_after/3`, re-armed at each save). It reads the player from the map instance (`player/2`) and saves
  without play minutes and logout time.
- **The second login waits.** `take_over/1` monitors the old session and its Zone connection, tells both, and returns
  when both have ended, so the character is saved when the new login is answered. After 5 s it refuses: Login answers
  `0x0C09 {0x45}`, WorldManager `0x0C15 {0x46}` (the codes of a database failure), with one `error` line.
- **No logout timers.** `0x1071` (exit countdown started) and `0x1072` (cancelled) are accepted without effect; the
  character leaves at once (the original keeps it for up to 13 s). `0x0C18` on the Zone connection is ignored: the
  session drives the leave.
- **Between two maps.** `0x0C18 {1}` while the session holds an open map-login ticket and no Zone connection (after
  `0x180A`, or after `0x1003` before the Zone login) drops the ticket with one `info` line; the player is saved
  already, so nothing else runs ([`map-change.md`](map-change.md)). A dropped ticket of a map change (also at the
  session's end and at a new `0x1001`) writes the game log row `world_lost` (`ticket_dropped`).
- **Kicked.** A GM's `&kickout` reaches the session by character name: the session sends `0x0C17 {0x068B}`, drops
  an open reservation (a map-change reservation writes the game log row `world_lost`, `ticket_dropped`), leaves the
  character group and tells its Zone connection, which closes with
  `connection closed: kicked` and runs the leave path (removed, saved). The session stays open until the client
  closes it with `0x0C18 {0}` (flow: [`gm-commands.md`](gm-commands.md)).
- **Sight.** `0x1805` to the players in sight is sent where the map instance removes a player (`remove/2`), with issue
  109; nobody sees another player yet.

## A save that fails

| When | Server log | Effect |
|---|---|---|
| auto-save, row gone | `error`, `Zone: auto-save failed: character <id>, character not found` | the player stays |
| auto-save, database | `error` from `Persistence` and `Zone: auto-save failed: character <id>, database failure` | the player stays |
| auto-save, player not on the map | `error`, `Zone: auto-save failed: character <id>, not on the map` | none |
| leave, row gone or database | `error`, `Zone: save at leave failed: character <id>, <reason>` | the player is removed anyway; `0x0C18 {1}` still goes on to the list |
| leave, map instance dead | `error`, `Zone: save at leave failed: character <id>, map instance lost` | nothing saved since the last save; game log row `world_lost`; `0x0C18 {1}` still goes on to the list |
| auto-save, map instance dead | `warning`, `Zone: connection closed: map instance lost` | the connection closes; nothing saved since the last save; game log row `world_lost` |
| any request (auto-save too) but the removal of a map change, map instance silent for 5 s | `warning`, `Zone: connection closed: map instance did not answer` | the connection closes; the leave on the way out saves the player if the map instance answers it |
| map change, the removal silent for 5 s | `info`, `Zone: left the world: character <id>, map <map>`, then `warning`, `Zone: connection closed: map instance did not answer` | saved by the connection itself, the map instance is not asked again; after a reconnect change (`depart/2`) the `world_left` row carries 0 minutes (the save before the removal added them) |
| leave, map instance silent for 5 s | `error`, `Zone: save at leave failed: character <id>, map instance did not answer` | nothing saved since the last save; game log row `world_lost`; `0x0C18 {1}` still goes on to the list |
| leave, saved | `info`, `Zone: left the world: character <id>, map <map>` | |
| `0x0C18 {1}` with an open map-login ticket and no Zone connection | `info`, `WorldManager: map-login ticket dropped: back to the character list` | the ticket is void; a later `0x1801` with it is refused (`no map-login ticket`) |
| WorldManager: the Zone connection does not answer the leave in 5 s | `error`, `WorldManager: the Zone connection did not confirm the leave within 5 s` | the session keeps the Zone connection: `0x1001` answers `0x1002 {0x145}` until it ends; with a silent map instance it races the Zone line above (see below) |

**A silent map instance at `0x0C18 {1}`.** The session waits 5 s for the Zone connection
(`Cluster.Sessions.leave_world/1`) and the Zone connection's leave waits 5 s for the map instance, so with a map
instance that does not answer the two timeouts end at the same moment and either can win. If the Zone connection
answers first, it has written `save at leave failed: character <id>, map instance did not answer`, the session clears
its Zone connection and `0x1001` is accepted again. If the session gives up first, it writes
`the Zone connection did not confirm the leave within 5 s` and keeps the Zone connection (`0x1001` answers
`0x1002 {0x145}` until it ends); the Zone line follows. In both outcomes nothing is saved and each `error` line is
written once. Known, older than issue 219 and not changed by it: a fix must choose the outcome and changes the
WorldManager's wait, which needs its own issue.
