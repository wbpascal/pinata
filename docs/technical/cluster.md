# Cluster

How the parts find each other and call each other (ADR 0002: fail simple).

## Names and groups

| Name | What |
|---|---|
| `{:global, {:login}}` | `Login.Tokens`, the login token process |
| `{:global, {:world_manager, world_id}}` | `WorldManager.World` of a world; its presence means the world is open |
| `:pg` group `{:zones, world_id}` | the `Zone.Maps` process of each Zone node of a world |
| `:pg` group `{:players, world_id}` | WorldManager connections that logged in (`Cluster.Registry.join_players/2`, `player_count/1`) |
| `:pg` group `{:session, user_no}` | the process that is the session of the account |
| `:pg` group `{:wm_handle, handle}` | the sessions with this session handle (`worldmanager` of `0x0C14`) |
| `:pg` group `{:character, world_id, key}` | the session whose character of this name is in the world (`key` = the name with ASCII letters lower-cased) |

The `:pg` scope `Cluster.Registry` is started by `Cluster.Root`. libcluster runs only when `cluster.nodes` is not empty, with `Cluster.Strategy.Epmd` and those hosts. `Cluster.Root` has that name because libcluster owns `Cluster.Supervisor`.

## Map table

WorldManager keeps which Zone node runs which map of its world (ADR 0002; `WorldManager.World`). A Zone node joins every world of `settings.world` with `Cluster.WorldManager.join_zone(world, zone_pid, {public_host, zone.port}, names)`: `names` are all plain field maps it can run (WorldManager does not load `FieldList`). The answer is the names it must run. The first joiner gets every map it offers; a later joiner only the maps no Zone node runs. A running map never moves.

When a Zone node is lost (monitor), each of its maps goes to the remaining Zone node that offered it with the highest `:erlang.phash2({map name, zone pid})` (rendezvous hashing), and each such node gets one `{:run_maps, world, names}` message; a map nobody else offered stays out of the table. `WorldManager.World.zone_of/2` returns `{:ok, %{node, host, port}}` of the Zone node that runs a map, or `:error`; character select and map change use it. The wait for a configured number of Zone nodes of ADR 0002 is fixed at 1: there is no setting. `public_host` of a Zone node must be an IPv4 address in text form (it goes to the client in a 16-byte field).

## Sessions

`Cluster.Sessions.take_over/1` makes the calling process the session of an account: it monitors every older member of `{:session, user_no}` (the older session and its Zone connection, which joins with `Cluster.Sessions.join/1` at the redeem), sends each `{:cluster, :session_replaced}` and waits until all have ended, so the character of the older session is saved before the new login is answered. Login and WorldManager answer `0x0C17 {0x683}` and close; the Zone connection leaves the world and closes. After 5 s it returns `{:error, :timeout}`: Login answers `0x0C09 {0x45}`, WorldManager `0x0C15 {0x46}`, each closing with an `error` line. `Cluster.Sessions.leave_world/1` asks a Zone connection to leave the world (`0x0C18 {1}`) and waits for its save, 5 s at most; a Zone connection that has ended counts as left. Flow: [`flows/leave-world.md`](flows/leave-world.md). `Cluster.Sessions.leave/1` ends it: Login's connection calls it when it hands the client to WorldManager, so the later WorldManager login does not cut the Login link. A token login (`0x0C37`) calls `take_over/1` too.

`Cluster.Reservation` is the struct of a reservation of a map login (kinds `:first_entry` and `:map_change`; fields `character_id`, `name`, `map`, `node`, and for a map change `x`, `y` and the parked `player`). `Cluster` owns it because WorldManager and Zone both use it and may not use each other (ADR 0001, ADR 0002). `Cluster.Reservation.Entry` is what a redeem returns: the reservation without the node, with the session's `world_no` and `user_no` (built by `Cluster.Reservation.entry/3` in the session).

`Cluster.Sessions.register_handle/1` puts the calling WorldManager session into the group `{:wm_handle, handle}` at world login. `Cluster.Sessions.redeem/2` is called by a Zone connection on `0x1801`: it calls every member with `{:cluster, {:redeem, name, node(), self()}}` (`handle_call/2` of the handler; an exit counts as no session). The first success returns `{:ok, session_pid, entry}`, `entry` a `Cluster.Reservation.Entry` built by `Cluster.Reservation.entry/3` in the session; otherwise the first refusal that is not `:no_session`, else `{:error, :no_session}`. A handle repeats after 65536 logins; the character name and the node decide. Flow: [`flows/enter-world.md`](flows/enter-world.md).

`Cluster.Sessions.reserve/2` is called by a Zone connection at a map change: it calls the session with `{:cluster, {:reserve, zone_pid, reservation}}` (the calling Zone connection; `reservation` a `Cluster.Reservation` of kind `:map_change` built by `Cluster.Reservation.map_change/6`: target map, position, node, the parked player struct); the session accepts it only from its current Zone connection, keeps it as a reservation of kind `:map_change`, drops its Zone connection and answers its session handle for `0x180A`, or `{:error, :no_session}` (no character in the world, another Zone connection, or the session has ended; 5 s at most). A `{:cluster, :leave}` call that reaches the Zone connection during the wait (the session waits for it in `leave_world/1`) is answered `:ok`, so the two calls never wait for each other. The new Zone connection redeems it with `redeem/2`. Flow: [`flows/map-change.md`](flows/map-change.md).

`Cluster.Sessions.map_login_done/1` is sent by the Zone connection to the session after `0x1803` (`{:cluster, :map_login_done}`, a message, no reply); the session answers it with the WorldManager burst ([`flows/map-entry.md`](flows/map-entry.md)).

`Cluster.Sessions.enter_world/2` puts the calling WorldManager session into the group `{:character, world_id, key}` when a Zone connection redeems its map-login ticket; `leave_world/2` takes it out when the session accepts a new `0x1001`, and the group drops it when the process ends. A closed Zone connection does not take it out (between maps). `find_character/2` returns `{:ok, pid}` of the first member on any node, ASCII letter case ignored, or `:error`. A whisper is passed on in three messages, no calls: `whisper/2` sends `{:cluster, {:whisper, from, whisper}}` to the receiver's session, which answers the talker's session with `whisper_delivered/2` (`{:cluster, {:whisper_delivered, whisper}}`, the receiver's stored spelling) or, when its character has left the world meanwhile, `whisper_refused/2` (`{:cluster, {:whisper_refused, receiver}}`). Flow: [`flows/whisper.md`](flows/whisper.md).

## Facades

A part reaches another part only through a facade module of `Cluster` (never a direct call). `Cluster.WorldManager.join_zone/4` is a `GenServer.call` of `{:join_zone, zone, address, offered}`, described under "Map table". `Cluster.WorldManager.expect_login/2` is a `GenServer.call` of `{:expect_login, request}` to the `WorldManager.World` of the world; the process answers `:ok` and stores the reservation. It exits when the world is not registered. Flow: [`flows/world-select.md`](flows/world-select.md). `Cluster.WorldManager.zone_of/2` is a `GenServer.call` of `{:zone_of, map_name}`: the Zone node that runs the map (node, host, port) from the map table, or `:error` when none runs it or the world is not registered; a Zone connection calls it at a map change ([`flows/map-change.md`](flows/map-change.md)). `Cluster.Login.create_token/2` is a `GenServer.call` of `{:create_token, user_no, user_name}` to `Login.Tokens`; it returns `{:ok, token}` or `{:error, :pending}` and exits when Login is not registered. Flow: [`flows/return-to-world-list.md`](flows/return-to-world-list.md).

## Node log

`Cluster.NodeLog` (registered under its module name) runs on every node in multi-node mode and is not started in single-node mode; `Cluster.Root` starts it. It monitors node connections (`:net_kernel.monitor_nodes/1`) and logs `Cluster: node <node> connected` (info) on `nodeup` and `Cluster: node <node> lost` (warning) on `nodedown`. The world lines are written by `Login.WorldWatch` (see `processes.md`).

## Data directory digest

`Cluster.DataDigest` (registered under its module name) runs on every node in multi-node mode and is not started in single-node mode (ADR 0006; `Pinata.Application` computes `GameData.digest/1` and passes it with `authority?: true` when the node runs the WorldManager part). It monitors node connections (`:net_kernel.monitor_nodes/1`) and sends the cast `{:digest, node, digest, authority?}` to the process of the same name on every node that is connected when it starts and on every `nodeup`. The receiver decides:

| Receiver | Sender | Equal digests | Different digests |
|---|---|---|---|
| any | any | nothing | |
| no WorldManager part | WorldManager node | | prints both digests to standard error ("Data directory digest mismatch, the node stops:") and calls `System.stop(1)` |
| WorldManager part | no WorldManager part | | logs an error naming the node and both digests, answers with its own digest, so the other node stops even when it missed the first announcement |
| same kind of node | | | nothing: two WorldManager nodes, or two Login or Zone nodes, do not check each other |

```mermaid
sequenceDiagram
    participant Z as Zone node (other data)
    participant W as WorldManager node
    Z->>W: connect
    Z-)W: {:digest, zone, digest_z, false}
    W-)Z: {:digest, wm, digest_w, true}
    Note over W: logs an error, answers
    Note over Z: prints both digests, System.stop(1)
```

Limits: the check is asynchronous, so a node runs unchecked until it sees a WorldManager node; the refused node is not disconnected on the network level (it stops itself); a node that never connects to a WorldManager node is never checked. The check is not a security measure.
