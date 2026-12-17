# Testing

Byte-compatibility with the 2016 client is proven by capture replay ([ADR 0008](../adr/0008-byte-compatibility-proven-by-capture-replay.md)). A Capture is converted into a Transcript, and a Replay test plays the Transcript against the server. The test client and the replay harness live in `test/support/`; this page describes both.

## Transcripts

A Transcript is a text file with one line per decrypted client-facing packet of one Capture. It lives in `test/replay/transcripts/<capture>.txt`. The Capture and its scenario notes are `re-data/captures/<capture>.pcapng` and `.md` of the reconstruction repo [`pinata-re`](https://github.com/wbpascal/pinata-re), cloned next to this one (`../pinata-re`). Elixir never parses pcap.

### Format

```
# transcript of 26_11_15_login-logout.pcapng (format: server/docs/technical/testing.md)
# start 1794732629.955599
1794732629.955599 login#1 S 0x0807 6301
1794732629.964827 login#1 C 0x0C65 3230313531313136...
1794732634.007957 wm#1 C 0x080D -
```

- Exactly two header lines start with `#`: the capture file name, and `start`, the timestamp of the first frame of the capture. The relative time of `docs/protocol/capture-validation.md` is `time - start`.
- A packet line has five fields separated by one space:
  1. capture timestamp, epoch seconds, six decimals;
  2. connection `login#N`, `wm#N` or `zone#N` (Login, WorldManager, Zone), numbered in order of first appearance in the capture; the ids are the same as in the normal output of `pcap_decode.py`;
  3. direction, `C` = client to server, `S` = server to client;
  4. opcode, `0x` and four upper-case hex digits;
  5. payload, the decrypted bytes after the 2-byte opcode, lower-case hex without separators; `-` when empty.
- Lines are in capture order across all connections. ASCII, `\n` line ends, newline after the last line.

### What a transcript does not hold

- Server-link traffic between the original processes.
- TCP open and close. Three captures hold no SYN/FIN frames at all; a connection opens before its first line.
- Opcode names and decoded fields (the normal output of `pcap_decode.py` has them).
- Masking: the `0x0C5A` password field is in clear, so captures must use test accounts only.

### Converting a capture

```bash
# in ../pinata-re; the argument is this server checkout
python3 -I tools/protocol-re/pcap_decode.py --transcript ../pinata <capture.pcapng> ...
```

Converting an unchanged capture rewrites the file identically. A capture is refused (message on stderr, exit 1, no file written) when a client-facing stream has a gap, a brute-forced (unseeded) decrypt or a framing problem other than ignored retransmits.

Before committing a transcript, review it for sensitive data: account names, password hashes, IP addresses, anything that looks like a real person, mail address or public host. The accounts in the eighteen transcripts are `admin` and `testaccountB` (MD5 hashes of the test passwords), IPs are the private LAN addresses `172.16.42.214` (server) and `172.16.42.231`, `172.16.42.15`, `172.16.42.239`, `172.16.42.174`, `172.16.42.27`, `172.16.42.33` (clients).

### Transcripts in the repository

| File | Packets | Connections | Scenario |
|---|---|---|---|
| `26_11_15_login-logout` | 26 | login 2, wm 1 | login, select world, see characters, logout |
| `26_11_15_login-errors` | 44 | login 3, wm 2 | wrong password, two clients on one account, first is kicked |
| `26_11_15_create-char` | 30 | login 1, wm 1 | create a character, then delete it |
| `26_11_15_37_login-heartbeat-refusals-delete` | 122 | login 6, wm 1 | login side: idle heartbeat, refusals, character delete |
| `26_11_16_37b_char-select-rename-refusals` | 495 | login 3, wm 3, zone 5 | character-select paths: create error, rename, character login error, rename right |
| `26_11_15_idle_in_world` | 208 | login 2, wm 1, zone 1 | enter the world and stand idle |
| `26_11_15_walk-run-portals` | 1057 | login 1, wm 1, zone 6 | walk, run, town portal to other maps |
| `26_11_15_14_second-client-in-sight` | 10954 | login 2, wm 2, zone 2 | two clients: B enters and leaves A's sight |
| `26_11_16_38_session-loss-kicks-char-select` | 2271 | login 15, wm 12, zone 10 | session loss, kicks, back to character select |
| `26_11_21_45_walk-sit-emote-stop-shout-whisper-cast-abort` | 1980 | login 2, wm 2, zone 2 | two clients: walk, sit, emote, stop, shout, whisper, cast abort |
| `26_11_21_52_stale-tutorial-rename-kickout-shn` | 1149 | login 8, wm 8, zone 6 | stale tutorial state, rename, `&kickout`, changed `MapViewInfo.shn`; bytes for hand-written tests |
| `26_11_15_21_items-drop-split-storage-use-shop` | 4416 | login 3, wm 2, zone 2 | items: split, merge, drop, pick up, destroy, use, rings, storage, sell and buy back, soul stones, full inventory |
| `26_11_15_21b_purchase-attr-write-fail` | 157 | login 1, wm 1, zone 1 | a purchase whose attribute write fails (database trigger); bytes for hand-written tests |
| `26_11_15_21c_expired-item` | 183 | login 1, wm 1, zone 1 | an item past its end time is deleted |
| `26_11_15_21d_stack-over-maxlot` | 185 | login 1, wm 1, zone 1 | a stack above a lowered `MaxLot`, zone restarted with the changed table; bytes for hand-written tests |
| `26_11_16_46_items-merge-buyback-refusals` | 972 | login 1, wm 1, zone 1 | stack onto a fuller and a full stack, buy-back and its refusals, soul stone limits |
| `26_11_15_buy-equip-storage-sell` | 737 | login 1, wm 1, zone 2 | buy, equip, storage, unequip, sell, then a portal, an attack and soul stones (the reconstruction's alias `shop`) |
| `26_12_04_53_items-bound-storage-arrange-equip-briefs` | 5444 | login 10, wm 7, zone 7 | scenarios 53 and 55, two clients: bound stack and account storage, buy-back, auto-arrange, drop cancel, pick-up right, equipment briefs |

In the two-client captures (scenarios 14, 21, 45, 52, 53) the connections are numbered in order of first appearance; in scenario 14 `login#1` / `wm#1` / `zone#1` are client A (`admin`) and `login#2` / `wm#2` / `zone#2` client B (`testaccountB`).

## Test code layout

`test/support/` holds test-only code: `TestClock`, `TestClient`, `TestDriver`, `TestFlow` (runs the effects of a Zone flow module without a socket, [`flow-modules.md`](flow-modules.md)), `TestMapFailure` (a stand-in for a map instance that fails at the heal after the write of an item use or a soul stone use), `TestPorts`, `Replay` and the `Replay.*` modules, and the load run (`Load`, `Load.Player`, `Load.Placement` and the script `load.exs` of `mix pinata.load`, see [`load-run.md`](load-run.md)). `test/test_helper.exs` loads it. It is not part of the application, so the `boundary` compiler and Dialyzer do not see it.

The telemetry tests are in `test/pinata/`: `figures_test.exs` (buckets, percentiles, merge, the printed text), `figures_peers_test.exs` (`Pinata.Figures.collect/0` over the three peer nodes) and `otel_test.exs`. `otel_test.exs` restarts the OpenTelemetry applications of the test VM and changes its `OTEL_TRACES_EXPORTER`, `OTEL_METRIC_READERS` and `OTEL_EXPORTER_OTLP_ENDPOINT` variables, so it is `async: false`; it restores both when it ends.

## Ports

No test listens on or connects to a fixed port. Every port comes from the operating system through `TestPorts` (`test/support/test_ports.ex`): `TestPorts.free(n)` binds `n` sockets on all addresses with port 0, reads the ports back and closes them. A port where a connect to `127.0.0.1` still succeeds afterwards is dropped and replaced: on Windows another program can listen on `127.0.0.1:9010` while our listener binds `0.0.0.0:9010` without an error, and the connections then reach the other program (Logitech G HUB does this on 9010).

- `test_helper.exs` calls `TestPorts.choose_app()` before it writes the test settings file, so the application of the test VM listens on three such ports; `TestPorts.app()` returns them (`%{login:, wm:, zone:}`) and `TestPorts.endpoint(part)` the `{host, port}` a test connects to.
- `TestPeers.start/0` takes three new ports per call; the digest test takes one more for its Zone node.
- `test/start_test.exs` restarts the application with the ports of `TestPorts.app()` (stopped at that moment, so free); the port-in-use test holds a listener on port 0 and names its port in the file.
- A test that starts its own `Net.Listener` passes port 0 and reads the port with `ThousandIsland.listener_info/1` (`test/login/login_test.exs`, `test/net/connection_test.exs`).
- The defaults 9010, 9110 and 9210 appear only as values: `test/settings_test.exs` checks the defaults, and packets of the captures carry 9110. A replay masks `port` of `UserWorldselectAck` whenever the WorldManager endpoint is not 9110, which with ports from the OS is practically always. The one exception is `test/support/smoke.exs`, which CI runs with the Login port 9010 (it takes the WorldManager port from the world-select answer): it runs against the published ports of the Compose example or the default ports of a release and is not part of `mix test` (see "Smoke test").

A port is free when chosen and is bound a moment later; another process can take it in between. macOS hands out port-0 ports in sequence, Linux at random, so on Linux a port just released can be handed out again to the next bind on port 0. `TestPeers.start/0` closes this window for the peers by choosing their ports after the peer VMs are up (each VM binds its distribution listener on port 0 while booting); for the application of the test VM the window is a few milliseconds. It stays open for the Zone node of the digest test (its VM boots after `TestPorts.free(1)`) and for the stop/start cycles of `test/start_test.exs` and `test/persistence/migrations_test.exs`. A collision shows as a failed start of the part: `cannot listen on port <n>: address already in use`.

## Test client

`TestClient` is a TCP client of the client-facing protocol. It frames, encrypts and decodes like the 2016 client. It starts its cipher when it receives the seed packet `0x0807`.

| Function | What |
|---|---|
| `connect(host, port)` | opens the connection, reads nothing, raises on failure |
| `try_connect(host, port)` | opens the connection, reads nothing: `{:ok, client}` or `{:error, reason}` |
| `recv_raw(client, timeout)` | next body (opcode and payload): `{:ok, body, client}` or `{:error, :timeout \| :closed}` |
| `recv(client, timeout)` | `recv_raw/2` and `Proto.decode/1`; adds `:unknown_opcode`, `:bad_size` |
| `poll(client, timeout)` | like `recv_raw/2`, but a timeout returns `{:timeout, client}` with the bytes read so far, so a client that polls loses no partial frame |
| `send_raw(client, body)` | encrypts, frames, sends; raises before the seed was received |
| `send_packet(client, packet)` | `send_raw/2` of `Proto.encode/1` |
| `expect(client, packet, timeout)` | asserts that the next packet is exactly `packet` |
| `close(client)` | closes the socket |

```elixir
client = TestClient.connect(~c"127.0.0.1", port)
{:ok, %Proto.Packets.MiscSeedAck{}, client} = TestClient.recv(client)
{:ok, client} = TestClient.send_packet(client, %Proto.Packets.MiscHeartbeatReq{})
client = TestClient.expect(client, %Proto.Packets.MiscHeartbeatAck{})
```

## Test driver

`TestDriver` (`test/support/test_driver.ex`) brings a player into the world over real sockets, on top of `TestClient`. `TestClient` stays the frame-level module: it knows packets, not the path of a client.

`in_world(endpoints, account, character, opts)` plays the path of the 2016 client:

1. Login: version check, login request, XTrap, the world list `0x0C0A`, the selection of world 0.
2. World login on the WorldManager with the key of `0x0C0C`, up to the character list `0x0C14`. The Login connection stays open, as the client leaves it.
3. The character login `0x1001` for the slot of the option `slot:` (default 0) and the three option pushes.
4. The map login `0x1801` on `127.0.0.1` at the port of `0x1003`, up to `0x1802`.
5. `0x1803` and the wait until the burst after it is read.

It returns a map with `wm` (the WorldManager connection), `zone` (the Zone connection), `wm_handle` (the session handle of `0x0C14`), `handle` (the object handle of `0x1802`), `port` (the Zone port of `0x1003`), `first` (the bodies up to `0x1802`), `second` (the bodies of the burst after `0x1803`) and, with `create:`, `id` (the character id). `endpoints` is a map with `login` and `wm` (`{host, port}`); `endpoints()` gives those of the test application.

Each option changes what the client sends or reads, and so what the server sends. A test picks the form its expectations were written for:

| Option | Default | What |
|---|---|---|
| `create:` | none | a map of character attributes: the account (password "pw") and its character in slot 0 are created first, a level-1 fighter at the start point of RouN unless the map says otherwise |
| `complete:` | `true` | send `0x1803`; with `false` the player stays in the loading step |
| `sync:` | `:heartbeat` | `:heartbeat` sends `0x0804` after the last packet of the driver and reads up to the `0x0805`; `:burst` sends no heartbeat and reads up to the last packet of the burst (`0x1802`, or `0x245F` after `0x1803`) |
| `wm_burst:` | `false` | read the WorldManager connection up to `0x182A`, the end of its burst after `0x1803` |

The stages are public for tests that stop on the way or check a stage byte for byte:

| Function | What |
|---|---|
| `login(endpoints, account)` | a Login connection up to the read `0x0C05`; the login answer is the next packet |
| `select(endpoints, account)` | `login/2`, the world list and the selection of world 0: `{key, login_client}` |
| `world_login(endpoints, account)` | `select/2` and the world login: `{wm_client, wm_handle}` after the character list |
| `char_login(wm, slot)` | sends `0x1001`: `{next_body, wm}` |
| `map_entry(endpoint, wm_handle, character, opts)` | a Zone connection with `0x1801` sent; options `complete:` and `sync:` as above |
| `complete(zone)` | `0x1803`, a heartbeat, and the burst up to the `0x0805` (after a `0x1809`) |

and the helpers every end-to-end test needs:

| Function | What |
|---|---|
| `connect(endpoint)` | opens a connection to `{host, port}` (or a bare port on `127.0.0.1`) and reads the seed `0x0807` |
| `wait_until(fun, tries)` | calls `fun` every 20 ms until it returns a truthy value; fails the test after `tries` sleeps (default 100) |
| `map_login(wm_handle, name)` | the body of the captured `0x1801` (idle capture) with this session handle and character name (default "Test1235") |
| `account(account, character, attrs)` | creates the account and its character, the values of `create:` |
| `endpoints()` | the Login and WorldManager endpoints of the test application |
| `leave!(players, call)` | closes the Zone and WorldManager connections of the players one after the other and waits each time until the session is gone (`TestSessions.count/1`; `call` as for `TestSessions.wait_none/1`, default the test VM); the last step of a test whose players see each other |

A test file does not define its own `connect`, `wait_until`, `map_login`, `leave!` or `in_world`; it imports them (`import TestDriver, only: [...]`). The two exceptions are `test/start_test.exs` and `test/net/connection_test.exs`: they open a raw socket below `TestClient` to test the framing. The load run (`Load.Player`) does not use the driver either: it runs against the release with its own pacing.

## Replay harness

`Replay.run/2` plays a Transcript and returns `:ok` or `{:error, %Replay.Failure{}}`. `Replay.assert_replay/2` fails the test with the failure message. Options:

| Option | Meaning |
|---|---|
| `stop:` | required: the last packet index to play, `:end`, or `{:cut, seconds, reason}` (a Replay cut, see below) |
| `endpoints:` | required: connection kind (`login`, `wm`, `zone`) to `{host, port}`; use `Replay.Topology.endpoints()` |
| `masks:`, `handles:` | per-test additions to the global lists |
| `close_after:` | packet indices; the harness closes the connection of that packet right after it (the transcript holds no TCP close) |
| `sync_after:` | packet indices; a heartbeat round trip after each, so the server has handled the packet before the clock moves on |
| `before:` | a map of packet index to a zero-arity function, run before the harness sends that client packet; the scenario 14 replay switches the random source to `TestRandomSpot` before `&linkto` (10773), so the free spot is the captured point; the scenario 53 replay switches it to `TestRandomRing` before the two `&linkto` onto a blocked cell (2483, 2912) and back before the `0x1803` behind each (2487, 2916), so the ring draws of `Zone.Placement` give the captured points |
| `deferrals:` | per-test additions to `Replay.Deferrals.global/0` (see Deferrals) |
| `map_names:` | `{packet_module, path}` of the server packets that carry the name of the map a connection is on, added to `Replay.Masks.map_names/0`; the handle scope per map follows it |
| `tick_offset:` | whole milliseconds, 0 or more, added to the first tick of a train (see Clock) |
| `late_ms:` | whole milliseconds, default 0: how far the clock may run ahead of a Zone server line whose packet has not arrived (see Clock) |
| `drop_after:` | packet indices; after each the harness kills the server side of that connection and expects the client to see the close |
| `timeout:` | milliseconds to wait for a server packet, default 2000 |

**Pacing.** Client packets are sent in capture order. Each one is sent after all earlier server packets of the Transcript arrived. Order is compared per connection only. A connection is opened right before its first line. All connections are closed when the replay ends.

**Clock.** The harness puts `TestClock` in as the clock source and sets it to the capture timestamp of every Transcript line (client, server and timer-driven) before the harness opens the connection or sends or expects the packet. Server lines on Login and WorldManager move the clock too; if the server may still be working on the client packet before such a line, `sync_after:` is the tool. The clock source is global, so replay tests are not async.

Three timers are scheduled through `Clock.send_after/3`: the tick of a map instance, the queue timer of a soul stone use of the Zone connection (`Zone.SoulStone`) and the per-minute expiry check of the Zone connection (`Zone.Removal`); heartbeat, game time and auto-save stay real timers. A flow test whose connection is the test process never moves the clock past a queued soul stone timer or the expiry timer (`test/zone/removal_test.exs` uses the real clock; an end time in 2020 is expired, one in 2099 is not): `TestClock.set/1` would wait 5 s for the test process; firing is tested over sockets (`test/soul_stone_test.exs`). `TestClock.set/1` fires every tick that is due at the new time, earliest first (the first of equal times first), moves the clock to its due time, and waits for the receiver (`:sys.get_state/2`, so a tick receiver is an OTP process; a dead one is skipped). A tick that is scheduled while a tick fires gets no offset, so the period stays exact. `tick_offset:` is added once, to a tick scheduled from outside a running tick (the first of a train): the Zone's first tick is not aligned with the capture. At the end the harness restores the clock source, erases the offset and delivers the pending ticks at once without waiting (`TestClock.reset/0`); dropping them would leave a map instance that waits for its tick without a tick.

The clock never runs backwards: a line whose timestamp lies below the clock leaves it where it is. **`late_ms:`**:
before a server line of a `zone#N` connection whose packet is not buffered yet, the harness runs a heartbeat round
trip; when the packet is still not there, it moves the clock on by at most 100 ms (up to `late_ms` in all) and runs a
round trip again, until the packet is there; then the line is compared as usual (a packet that never comes is still
`:missing`). The reason is the tick-driven appears of a walk: the original handled a client packet 5 to 60 ms after
it was captured and ticked at its own phase, so in `walk-run-portals` a simulation puts each NPC appear between
28 ms before and 54 ms after its captured time, plus up to 100 ms of tick phase. With the clock held at the line's
timestamp that replay fails for every tick phase; with `late_ms: 200` it passes for all. A packet of an `:extra` Deferral that is buffered at such a line is dropped first and the wait runs then, so a dropped packet does not hide a late one (scenario 21: the `0x201C` of Blacksmith James in front of a tick-driven NPC appear).

**Zone heartbeat round trip.** After every client packet on a `zone#N` connection (except a client `0x0804`, whose `0x0805` answer is a Transcript line) the harness sends a heartbeat and reads until the `0x0805` answer. The server packets read on the way are buffered per connection and compared at their own Transcript lines, so the Zone has handled the packet, and sent its answers, before the clock moves on. The Zone must have finished a client packet, map instance included, before its connection answers the next `0x0804`. A buffered packet that no line asks for is an extra packet at the end. A connection the server closed meanwhile is not a failure there (it is for a packet in `sync_after:`).

**Server-side drop.** `drop_after:` finds the server-side process of a connection among the TCP ports of the node of the part: the port whose remote port is the local port of the client socket and whose own port is the port the client connected to. It waits until that process has ended the callback it is in (`:sys.get_state/1`), so every packet of the handled client packet is sent, kills it (`Process.exit(pid, :kill)`), then reads the client socket until it is closed. Another packet on the way is an `:extra` failure, no close within `timeout:` a `:missing` one. The connection is then gone from the replay; the transcript holds no TCP close.

**Two clients.** Connections named `zone#1` and `zone#2` are two clients on the Zone listener; they share the handle scope of a map (see Handle map).

**Stop point.** Packets with an index above `stop:` are not played. Each Replay test plays everything of its capture that the milestones built so far cover:

| Capture | Played | Not played yet |
|---|---|---|
| `login-logout` | `:end` (the capture never enters the world: no map entry) | – |
| `login-errors` | `:end`, with the second login that cuts the first (`0x0C17`) | – |
| `create-char` | `:end`, creation and delete included | – |
| `37_login-heartbeat-refusals-delete` | 1 to 70: both creations (indices 31/32 and 39/40), the delete between them and the way back to the world list. Then one connection per test: `login#3` (71 to 90) with the world closed, `login#4` (91 to 108) with the world full, `login#5` (109 to 115) with account B blocked, `login#6` (116 to 122) with account B not login-able | – |
| `37b_char-select-rename-refusals` | 1 to 26: the character list, the refused create (`0x1404 {0x181}`) and five heartbeats | from 27 on: rename (`0x140F`), character login and the Zone connections, milestone 2 |
| `idle_in_world` (`milestone2_test.exs`) | `:end`: login, character login, the map login `0x1801`, both map-entry bursts, the WorldManager burst, the login-time requests, the idle minute, the leave (`0x2012`, `0x1071` and the option saves get no answer), `0x0C33` and `0x0C18 {0}`, the token login at Login | deferred: mob moves (milestone 4), the reset of abstate 291 with its `0x1035` at 145 and 146 (milestone 4), the expiry of the pick-up mini-mon at 161 to 168 (milestones 3 and 9), the Kingdom Quest notices (milestone 10) |
| `walk-run-portals` (`milestone2_test.exs`, `late_ms: 200`) | `:end`: login, character login, the map entry, the walks, runs and stops (no other player: nothing relayed), the NPC appears of the steps, the five map changes (the town portal `0x181A` at 228, 343, 453, 583 with `0x181B` and `0x180A`; the gate `0x200A` at 847 with the menu `0x3C01` and "Yes" `0x3C02` at 856), each new Zone connection with the full burst and the WorldManager connection with `0x5826` and `0x182A`; the client closed each old Zone connection after its `0x180A` (`close_after:` 231, 346, 456, 586, 857) | deferred: the target select `0x2401` (combat), the clicks on the town portal NPC with `0x243D` and the menu `0x201C` (NPC menus), the late `0x1035` (milestone 4), the arrival placement and its sight border effects (milestone 4) |
| `38_session-loss-kicks-char-select` (`milestone2_test.exs`) | to the cut at 768 s: back to character select and the same character again, quit, the Zone connection reset by the server (`drop_after:` 386), a second client of the account, the reset again (`drop_after:` 547), the killed client (`close_after:` 718, 722), the login after it, the first `&getmoney` (index 870) with its `0x1033` byte for byte, up to the return to character select; the `0x300A` after the `0x1033` (index 872) is an `:absent` deferral (Z11-B32 fixed) | behind the cut: the second character-select round and the zone kills (issue 101; the killed-map test of `test/leave_world_test.exs` covers the rule) |
| `45_walk-sit-emote-stop-shout-whisper-cast-abort` (`milestone2_test.exs`, `late_ms: 200`) | to the cut at 471 s: two players A and B in sight of each other, the walk and run relays, the sit `0x2020 {7}` and the jump, the dance three times and the step that ends it (`0x2021` to both, `0x2025` to A), B leaving and entering A's sight at run speed (`0x1C0E`, `0x1C06` with B's emote state), the shout out of sight and the whisper to an unknown name | behind the cut: `&mb`, the mob, B's death and town revive, the casts (combat, milestone 4); deferred: B's GM setup at 104 to 152 s (items, stats, skills), the box 12 `0x1047` (mini-house, milestone 11) and the `0x3001` of the mushroom house at 243, 280 and 282 (milestone 11), the bow and the `y` of B's appear at 888, the `0x1C0E` of object 14204 at 879, abstates, the regular `0x1035`, the mob chat; masked: the positions of the move relays (below) |
| `14_second-client-in-sight` (`milestone2_test.exs`, `late_ms: 200`) | `:end`: A (`Test1235`, admin level 100) and B (`X14B`, created in the capture, tutorial skipped), both entries, the moves and the sight between them, shouts, whispers, the stance, emotes and jumps, and A's GM commands: `&hide` (1086, 1087), `&show` (1110, 1112), `&dimensio 1` (1148), `&dimension 1`, `-1`, `-1`, `70000`, `0` (1150, 7139, 8418), `&linkto` with its `0x1809` (10774, the free spot of `TestRandomSpot`) and `0x1805` (10775), the map entry after it | deferred: the combat of step 5 (milestone 4), the P02-B27 storm 431 s to 492 s (fixed by decision), the packets of the dimension exchange (issue 154), abstates, monsters, items, the regular `0x1035` |
| `21_items-drop-split-storage-use-shop` (`milestone3_test.exs`, `late_ms: 200`) | `:end`: A (`Test2`, admin level 100) and B (`X14B`), both entries, A's GM setup (`&cleariv`, `&getmoney`, `&makeitem`), split and merge, uses at full HP, drop and pick-up, the boots B picks up when the pick-up right ends, destroy, the potions, the rings, the account storage (item and cen, in and out), sell and buy-back at Blacksmith James, the soul stones (purchase, `&sethp 1`, `&setsp 1`, use), the Kingdom Quest pick-up limit, the full inventory | – (`&levelup` and `&fullpoint` are seeded, the fights are deferred: "Deferrals of `21_items-drop-split-storage-use-shop`") |
| `buy-equip-storage-sell` (`milestone3_test.exs`, `late_ms: 200`) | to the cut at 105 s: `Test2` (admin level 100) in RouN buys the weapon 751 at Blacksmith James (`0x3003` at 136 with `0x1033`, `0x3001`, `0x3004`), wears it, takes it off and wears it again (`0x300F` at 179 and 273, `0x3012` at 265, each with `0x3002`, `0x3001`, `0x3011`), opens the account storage at the storage keeper (`0x200A` at 234, `0x201C`, `0x201D`, four `0x3C08`), moves three items into it (`0x300B` at 245, 249, 253, each with two `0x3001` and `0x300C`) and closes it (`0x304D`), opens the item merchant (`0x201C`, `0x3C0B` at 328) and James again (`0x3C09` at 353) and sells two items (`0x3006` at 355 and 360, each with `0x1033`, `0x3001`, `0x305C` and `0x3005`; the buy-back handles 0 and 1 are compared exactly) | behind the cut: the Slimes, the soul stones (they depend on combat damage) and the random drop (combat, milestone 4; soul stones are covered by the replays of scenarios 21 and 53, the portal by `walk-run-portals`); deferred: see "Deferrals of `buy-equip-storage-sell`" |
| `46_items-merge-buyback-refusals` (`milestone3_test.exs`, `late_ms: 200`) | `:end`: `&cleariv` and the `&makeitem` of the setup, the stack onto a fuller and a full stack (`0x300B`), the storage (the four `0x3C08` in page order, the stack into cell 3, `0x301C`, `0x301E`), four sales with their buy-back entries `0x305C` (handles 0 to 3), the buy-back onto an empty cell, the purchase `0x3003`, the seven level refusals, the full inventory (46 `&makeitem`, `0x305A {0x366D}`), 36 HP soul stones `0x5001`; then the database is compared with the snapshot "after logout" | deferred: the level refusal answer (Z04-B2 fixed), the quest dialog of Blacksmith James (milestone 5), fame and gamble coins after the purchase, the mushroom house (milestone 11), target select and cease fire (milestone 4), abstates, the regular `0x1035`, Kingdom Quest notices, three NPC appears at the sight border |
| `53_items-bound-storage-arrange-equip-briefs` (`milestone3_test.exs`, `late_ms: 200`) | `:end`: A (`X53A`, admin level 100) and the six logins of B (`X53B`, admin level 100). Scenario 53: the two KQ potions of cells 0 and 1 removed at A's map login (two `0x3001`, 128 and 129), the storage at Storage Keeper Raina (four `0x3C08` in page order), the move out of the storage refused with the storage closed (`0x300C {0x246}`) and with a full inventory (`{0x20A}`), the drop with its menu, the move into the emptied cell, the sale of a stack in two parts and the two buy-backs at Blacksmith James (handles 0 and 1), `&getmoney`, four HP soul stones at Healer Julia. Scenario 55: the auto-arrange `0x304A` four times (the run, twice nothing to move, `0x304B {0x30A9}`), the cancelled drop (`0x3025 {0x1829}`), the sixteen `&linkto` that arrive (fifteen of B, one of A; two of B onto a blocked cell with a free one near, placed by `TestRandomRing`), the ground items between A and B (`0x1C0A` with and without the pick-up bit, the re-broadcast after 20 s, the vanish after 60 s, `0x300A {0x345}` three times, `{0x343}` from another dimension, five pick-ups with `0x3014`), `&dimension 1` and `&dimension 0`, the equipment briefs `0x1C03`, `0x1C04` and `0x1C05` and A's look in B's `0x1C07`, both quits; then the database is compared with the snapshot "after logout" | deferred: B's five `&linkto` onto blocked ground with their kicks (`close_after:` 1147, 1321, 1530, 1846, 2708), the quest dialogs of Raina and James (milestone 5), the stale pick-up bit of `0x1C0B` (Z18-B16 fixed), the three differences of P02-B27 for ground items and the dimension exchange, the spam filter row `0x0845`, the mushroom house (milestone 11), abstates, monsters, the regular `0x1035`, Kingdom Quest notices, positions that depend on the original's handling delay, and four differences no decision covers ("Deferrals of `53_items-bound-storage-arrange-equip-briefs`") |

`milestone1_test.exs` can replay one connection of a capture (it keeps only the packets of that `conn`, the indices stay). The world is closed by stopping its WorldManager process and full with 2375 players in the `:pg` group; the flags of account B are set through `before:`. The `37b` setup gives `Test2` the rename right (the capture's prep made its `tCharacterChangeID` row), so the rename-right fields of `0x0C14` are compared byte for byte without masks.

`0x140F` and `0xB409` of `37b` are not replayed (the fixed P02-B42 and P02-B34 change the answers). `test/world_manager/character_rename_test.exs` covers them with the request bytes of the transcript; for `0xB409` with the right of `Test2` set, the answer to index 230 equals index 231 byte for byte and the answer to index 226 differs from index 227 only by the slot (P02-B34 fixed).

**Timer-driven opcodes.** `0x0804` (heartbeat), `0x080E` (game time) and `0x0849` (server time) come from timers. `S` lines with these opcodes are not expected, and received packets with these opcodes are dropped. Client lines are always sent, so the `0x080E` answer to the client's `0x080D` is not compared by a replay; `test/world_manager/character_list_test.exs` checks its bytes. The original sends `0x0849` every full minute; the capture shows it 4 ms before the minute, so no injected clock can place it. The rebuild sends only its first-join copy in the WorldManager burst, which `test/map_entry_test.exs` and `test/world_manager/server_time_test.exs` check.

**Extra packets.** At the end the harness sends a client heartbeat on every open connection and reads until the `0x0805` answer. Anything else read before it is an extra packet. A connection the server closed has no extras. Packets of the module of an `:extra` deferral are dropped at this check as well.

**Unsent check.** `Replay.unsent(transcript, opcodes, opts)` returns the indices of the client packets with one of `opcodes` that are not sent as captured: a Deferral takes them out (`:unsent`, a `:mobs` exclusion) or replaces them (`:instead`). Its options are those of `run/2` that decide which packets are played and kept: `deferrals:` (default `[]`, added to `Replay.Deferrals.global/0`), `stop:` (default `:end`) and `map_names:` (default `[]`). Packets behind the stop point or a Replay cut are not counted (a cut is declared by decision). `Replay.assert_sent/3` fails the test when that list is not empty, one line per index with its opcode. Every item replay test calls it with the client opcodes of milestone 3 (`@item_opcodes` of `test/replay/milestone3_test.exs`), as scenario 14 asserts that none of its GM command lines is deferred.

**Failures.** `kind` is `:mismatch` (bytes differ), `:unexpected` (other opcode), `:missing` (timeout or closed connection), `:extra` or `:handle`. The message looks like this:

```
replay of handwritten failed: byte mismatch
connection: login#1
packet index: 3
opcode: 0x7F01 unknown
  code: expected 0200, got 0100
```

The opcode name comes from `docs/protocol/opcodes.json`. The field lines need a packet module (found through a mask or handle entry, else `Proto.Packets`); without one the line is `payload: expected ..., got ...`.

## Masks

A Mask is `{packet_module, path, reason}`. The field is zeroed in both payloads before the comparison. The reason is required: an empty reason or an unknown field raises `ArgumentError`. `Replay.Masks.global/0` is the one list of masks every replay uses (the seed, the payload byte of `0x0C66` L00-B1, the `ip` of `0x0C0C`, and `delinfo` (P02-B1) and `kq_date_unused` (P02-B7) of the AVATAR in `0x0C14`, `kq_date_unused` of the AVATAR in `0x1406`, the `chrregnum` of `0x10E4`, `0x10E7` and `0x10EA` (Z18-B19), the `slot` of `0x1C05` (Z18-B10), the byte of `0x182A` (P02-B2), the `stray` byte of `0x302D` (P02-B3) the first byte of `0x2011` (Z09-B54), the `flag` of `0x200D` (P02-B29), the `item_link_count` of `0x200F` (W04-B4) and the `moveattr` of `0x2018` and `0x201A` (Z02-B2), the `zone_ip` and `zone_port` of `0x180A` (server address, as for `0x1003`), and `x` and `y` of `0x3C01` (the player's server position at the click: the original's mover lags by its tick phase; `test/map_change_test.exs` checks the values)); a test adds its own with `masks:`. A path is a field name or a list of names through nested structs and arrays (`[:items, :id]` is the `id` of every element).

**Positions of a mover.** The server computes the position of a mover at the millisecond it handles a request; the capture gives that instant only within the delay of the relay line (10 to 45 ms; one unit at run speed is 8 ms). The scenario 45 replay therefore masks `from_x` / `from_y` of `0x2018` / `0x201A` and `x` / `y` of `0x2013`. A simulation of `Zone.Mover` over the capture found, for each of the 108 relayed requests before 471 s, a handling delay inside that bound that gives the captured position. The exact bytes at a set clock are in `test/movement_test.exs` and `test/zone/mover_test.exs`.

Paths resolve to byte ranges through `mod.__packet__().layout`, a list of `{name, offset, size, sub}` per field (offset in the payload; for an array the offset of its count and size `nil`). A `bits` field masks its whole byte.

Besides a field path, a Mask path has four forms (`Replay.Masks.path/0`):

| Path | Excludes | Example |
|---|---|---|
| `{:bits, field_path, mask}` | only the bits set in `mask` (1 to 255) of a one-byte field; the other bits are compared | `{CharClientItemCmd, {:bits, :flag, 0xFE}, reason}`: bit 0 of the flag is compared |
| `{:last, n}` | the last `n` bytes of the payload | `{MenuOpenstorageCmd, {:last, 1}, reason}` |
| `{:from, fun}` | everything from the offset `fun.(payload)` to the end; the offset is computed per payload, the captured and the received one | `{Proto.Packets.ItemSellItemInsertCmd, {:from, &Replay.Items.sell_tail/1}, reason}` |
| `{:ranges, fun}` | the byte ranges `fun.(payload)` returns, a list of `{offset, size}`; computed per payload, the captured and the received one; a range behind the end of the payload is left out, one across the end is cut | `{Proto.Packets.ItemCellchangeCmd, {:ranges, &Replay.Items.title_stale(&1, 4)}, reason}` |

`:payload` Deferrals accept the same paths (they are validated by `Replay.Masks.validate!/1`). A handle path is always a field path.

**Item masks.** Six entries of `Replay.Masks.global/0` cover the stale bytes of the item packets: the flag bits 1 to 7 of `0x1047` (`{:bits, :flag, 0xFE}`; no bug id: the reconstruction notes in Z12 §6 and `capture-validation.md` batch 1 that the original writes only bit 0, `invenclear`; bit 0 stays compared), the bytes of `0x305C` behind the item's attribute (P02-B16: the original sends a fixed 105 bytes; the item handle and the attribute stay compared) and the last byte of `0x3C08` (P02-B17: one unwritten byte behind the items of a storage page), and the bytes behind the NUL of a weapon's user title in `0x3001`, `0x3002` and the buy-back entry of `0x305C` (`{:ranges, fun}` with `Replay.Items.title_stale/2`; no bug id: a weapon the original creates, such as the weapon 751 bought at 19.3 s of `buy-equip-storage-sell`, keeps old stack bytes in the 21 title bytes at attribute offsets 0x1B to 0x2F and stores them, so every later packet of that weapon shows them; the title text, its NUL and the bytes around the title stay compared; `test/shop_test.exs` asserts the rebuild's zeros). The rebuild sends zeroes for all of them. The mask of `0x305C` sits on `Proto.Packets.ItemSellItemInsertCmd` and the mask of `0x3C08` sits on `Proto.Packets.MenuOpenstorageCmd`; any future unbuilt packet mask sits on a stand-in module of `Replay.Unbuilt` (`test/support/replay/unbuilt.ex`) until its issue defines it in `lib/proto/`, and a test of `test/replay/harness_test.exs` fails while a stand-in and a registered packet share an opcode.

Where the tail of `0x305C` starts depends on the item: `Replay.Items.attr_size/2` gives the wire size of an item's attribute by its `ItemInfo` class (the table of the reconstruction, `docs/pseudocode/db/D07-character-reward-items.md` §1.3; for some classes a count byte inside the attribute adds to it). `test/replay/items_test.exs` checks the table against all 793 item records of `0x1047` and `0x3C08` in the Transcripts of the repository, so it is an oracle independent of server code. `test/proto/item_attr_test.exs` checks the attribute structs `Proto.Packets.ItemAttr` against it: every record decodes and encodes byte-exactly (after `Replay.Items.without_stale/2` zeroes the stale bytes behind the NUL of a weapon's `usertitle`), with the size the table gives.

## Deferrals

A Deferral is a part of a capture the rebuild does not reproduce yet; the replay leaves it out and names the milestone that builds it, so the gap is visible in the code. Every entry has a milestone (a positive integer) and a reason (a non-empty text); `Replay.Deferrals.validate!/2` raises `ArgumentError` otherwise, for a field that does not exist, for an `:unsent` or `:instead` entry that names a line of the wrong direction (the client index must be a client line, each answer a server line), for an `:instead` or `:added` entry whose packet is no packet struct, for an `:added` entry whose index is no client line, for a client index that more than one `:unsent` or `:instead` entry names, and for an `:added` entry on a client packet that an `:unsent` or `:instead` entry takes out. The milestone that builds the part removes its entries. Forms:

| Form | Effect |
|---|---|
| `{:payload, Reply, :token, 4, "reason"}` | the field is not compared (like a Mask); `:all` instead of the field accepts the whole payload of that opcode, any size, no handle binding; the opcode still has to arrive |
| `{:payload, [12, 14], Reply, :token, 4, "reason"}` | the same as `:payload` (a field or `:all`), but only for the server packets of these Transcript indices; an index that is not a packet of that module raises |
| `{:absent, Box, 4, "reason"}` | the server packets of that module are taken out of the Transcript: the rebuild does not send them yet |
| `{:absent, [146, 161], 4, "reason"}` | these server packets are taken out, by Transcript index: for an opcode the rebuild also sends where it is built (a late `0x1035`); an index that is not a server packet raises |
| `{:unsent, 12, [13, 14], 4, "reason"}` | the client packet with index 12 and the server packets 13 and 14 are left out, by Transcript index (GM commands share the chat opcode, so an opcode cannot name them); the replay continues with a later packet |
| `{:instead, 12, [13, 14], %ActChatReq{…}, 4, "reason"}` | the built packet is sent in place of the client packet 12, as built (`Proto.encode/1`; handle fields are not rewritten); the server packets 13 and 14 are left out; right after it the harness runs a strict heartbeat round trip on that connection (any connection kind) and drops the server packets read in it without comparison, so the replacement's own answers are gone before the next line is played; packets it causes on another connection are not dropped. For a stretch where a later milestone's command only prepares state that a command of the current milestone can prepare as well. Used by scenario 21: `&sethp 632` in place of `&staticdamage 1`, of `&staticdamage` and of one `0x2401` (milestone 4) |
| `{:mobs, %{appear: ..., lists: ..., gone: ..., about: ..., npc?: fun}, 4, "reason"}` | the monsters of a map are left out per object (below) |
| `{:extra, Box, 3, "reason"}` | server packets of that module that arrive where the Transcript expects another opcode, and at the end-of-replay check, are dropped: the rebuild sends a packet the original leaves out (the dimension exchange of `&dimension`, issue 154) |
| `{:added, 12, %Box{…}, 3, "reason"}` | the built packet is an answer to the client packet 12 that the capture does not have: it is inserted as a server line of that connection right after 12 (index 12, time of 12) and compared like a captured line, masks and handle map included, so its handle fields hold the capture's values; several entries on one client packet follow in entry order. It is read at the clock of 12: `late_ms:` does not move the clock for it, so a timer reply of a later time cannot stand in for it. The list repacking of `:mobs` leaves added lines as they are, each entry requires its own packet, and a client packet with `:added` entries that a `:mobs` exclusion takes out raises. Before 12 is sent the harness runs a strict heartbeat round trip on that connection and fails with `:extra` on any packet read in it that no `:extra` entry drops, so a copy that arrived earlier cannot stand in for the answer. A timer-driven opcode (`Replay.timer_driven/0`) as the packet raises in `validate!/2`, and `close_after:` or `drop_after:` on 12 raises in `Replay.run/2`. For the expected difference of a fixed original-server bug, where an `:extra` would also let the packet be missing or arrive elsewhere. Used by scenario 53: `0x1805 {10505}` and `0x1C0A {10505}` to B at `&dimension 1` and `&dimension 0` (P02-B27) |

The global list is `Replay.Deferrals.global/0` (empty until the issue that defines a packet adds its entry); a test adds its own with `deferrals:`. Packet indices stay as they are, so failures name the line of the Transcript file.

**Deferrals of `idle_in_world`** (`test/replay/milestone2_test.exs`; packets nobody defines yet get stand-in modules with `opcode/0` at the top of the file):

| Entry | Milestone | Reason |
|---|---|---|
| `{:payload, CharOptionImproveGetShortcutdataCmd, :all}` (`0x7032`) | 4 | shortcuts: the placeholder sends an empty list |
| `{:payload, …, :all}` `0x7033`, `0x7034` | 6 | options (key map, game options): the placeholders send empty lists |
| `{:payload, CharClientBaseCmd, :fame}`, `:stat_distribute` | 4 | no column yet |
| `{:payload, …, :all}` `0x10CE`, `0x441E` | 5 | quests |
| `{:payload, …, :all}` `0x103D`, `0x103E` | 4 | skills, passives |
| `{:payload, CharClientChartitleCmd, :all}` | 6 | titles |
| `{:payload, CharClientChargedbuffCmd, :all}` | 9 | charged buffs |
| `{:payload, MapLoginAck, :param}` | 4 | parameters |
| `{:unsent, 44, [46]}` (`0x7C06`) | 2 | order race of the original: its `0x7C07` came between `0x7005` and `0x700D`; checked by `test/map_entry_test.exs`. No milestone removes it |
| `{:payload, …, :all}` `0x7005`, `0x700D` | 6 | options |
| `{:unsent, 52, [127, 128, 129, 130]}` (`0x581B`) | 10 | order race (the original's `0x581C` came after the WorldManager burst) and the Kingdom Quest list `0x581D`; `0x581C` is checked by `test/map_entry_test.exs` |
| `{:mobs, …}` `0x1C08`, `0x1C09`, `0x1C0E`, and the moves `0x2018`, `0x201A`, `0x2013` through `about:` | 4 | the monsters of the map and their moves (mobs); the NPC elements of `0x1C09` are compared |
| `{:absent, …}` `0x242A`, `0x2429`, `0x1C18` | 4 | abstates |
| `{:payload, CharStatRemainpointCmd, :remain}` | 4 | stat points |
| `{:payload, [indices], ActNoticeCmd, :all}` (every replay, `from_notices/1`) | 2 | the address of the capture's client in the "From" notice; the rebuild sends the address of the test client. No milestone removes it |
| `{:unsent, i, [answer]}` for each `&adminlevel` after `0x1803` (every replay, `admin_levels/1`) | 2 | order race of the original: it answers inside the `0x1803` burst, the rebuild after it (`test/gm_command_test.exs`). No milestone removes it |
| `{:absent, …}` `0x10BD` | 9 | auto-pick |
| `{:payload, CharChangeparamchangeCmd, [:params, :value]}` | 4 | parameters |
| `{:payload, KqJoiningAlarmList, :all}` | 10 | Kingdom Quest |
| `{:payload, CharClientNewbieGuideViewListCmd, :all}` | 11 | newbie guide |
| `{:absent, …}` `0x2428` | 4 | the reset of abstate 291 |
| `{:absent, [163, 164]}` (`0x3002`) | 3 | the original checks at its WorldManager minute change, the rebuild 60 s after `0x1803`; no milestone removes it |
| `{:extra, ItemEquipchangeCmd}` | 3 | the rebuild's own `0x3002` of the expiry check; no milestone removes it |
| `{:absent, [indices]}` for each box 12 `0x1047` (every replay, `box_12/1`) | 11 | the mini-house items (the mushroom house 31000, furniture) are not loaded; the rebuild sends no box 12, as the original for an empty box |
| `{:absent, [167, 168]}` (`0x240E`, `0x240F`) | 9 | HP and SP after that expiry; the built ones of the burst stay |
| `{:absent, [146, 161, 162, 166]}` (`0x1035`) | 4 | the late `0x1035`; the built one at 133 stays |
| `{:absent, …}` `0x581F`, `0x5824` | 10 | Kingdom Quest |
| `{:unsent, 191, []}` (`0x0C18 {0}` on the Zone connection) | 2 | the rebuild closes the Zone connection when the session ends one line earlier; the client's copy would race that close. No milestone removes it |

**Deferrals of `38_session-loss-kicks-char-select`**: the shared ones above without the idle-only entries (the order races at 44 and 52, the mini-mon, 191), plus the two order races of every world entry (`0x7C06` with its `0x7C07`, `0x581B` with its `0x581C` and three `0x581D`), `{:unsent, …}` for the `0x302C` and `0x3020` the client sent before the end of the `0x1803` burst (the original answered inside it; milestone 2, no milestone removes it), `{:absent, …}` `0x1C0E`, `0x1C08` (mobs, milestone 4), `{:absent, [indices]}` for each `0x1035` after the `0x3021` of its connection (milestone 4) and `{:payload, [429, 574], UserLoginworldAck, [:avatars, :kq_date]}`, `[:avatars, :kq_date_sec]` (milestone 2; the list at 146 is compared): the original saves about 10 s after a session ends (the logout linger the rebuild leaves out, issue 94), and the lists at 429 and 574 show that time. No milestone removes it.

**Deferrals of `walk-run-portals`**: the shared ones of `idle_in_world` without the idle-only entries, plus the order races at 44 (`0x7C06` with its `0x7C07` at 47) and 49 (`0x581B` with `0x581C` and three `0x581D`), the later `0x581B` at 254, 370, 480, 610 and 882 (`{:unsent, i, []}`, milestone 10: with the first one left out the rebuild would answer the second with `0x581C`; only the first of a session is answered), the `0x302C` and `0x3020` at 58 and 59 sent before the end of the `0x1803` burst (answers 124 and 131), the late `0x1035` of each connection (139, 172, 173, 331, 444, 451, 452, 557, 698, 787, 788, 966, 1016, 1017; milestone 4, the built one of each map entry stays), the target select `0x2401` at 222, 336, 445, 567 and 846 with its `0x2402` (combat, milestone 4), the cease fire `0x243D` at 851 (combat, milestone 4), the cease fire `0x243D` at 225, 340, 450 and 571 after the clicks `0x200A` on the town portal NPC (combat, milestone 4; the menu `0x201C` of each click is compared), `{:payload, [368, 608], MapLoginAck, :x}` (the original moved the arriving player off the town portal NPC's cell, x + 25; the placement search comes with mob spawns, milestone 4), the NPC appears at 706 and 733 at the sight border right after that arrival (the original's positions are 25 units off, so they cross the border in other slices; milestone 4) and the `0x1C0E` at 761 of an object never shown on the connection (mobs, milestone 4).

**Deferrals of `14_second-client-in-sight`**: the shared ones of `idle_in_world` without the module-wide `:absent` of `0x242A` and `0x2428` (they would hide `&hide` and `&show`; the abstates of the login protection are deferred by index), the order races of both entries, the late and regular `0x1035`, the `0x3001` of the mushroom house at 297 and 310 (milestone 11) and B's booth size, the title of `Test1235` in its `0x1C06` (titles), two NPCs at B's sight border in the other order (`:payload, :all` at 354 and 356: tick phase, no milestone removes it), the positions of a running player at a tick or a `0x1C01` (no milestone removes them), the combat of step 5 (`:unsent` client packets 653 to 1023, stand-in modules for `0x2402`, `0x2435`, `0x243D`, `0x2447` to `0x2457`, `0x240B`, `0x1C0A`, the HP / SP changes of the fight by index), the HP change counter after the fight, and computed by `computed_deferrals/1`: the P02-B27 storm between `&dimension 1` and `&dimension 0` (the other player's `0x1C06` / `0x1C0E` and the move resent behind an appear, to A also NPC appears and deletes, and the `0x1C01` answered inside it; reason names P02-B27 and 431 s to 492 s), the `0x1C01` for a monster (its answer goes to `:mobs`) and the moves and deletes of monsters by index (to a GM in dimension -1 the original relays monster moves before their next appear); per test, `:extra` for `0x1C0E`, `0x1C06` and `0x1C08`: the dimension exchange of `&dimension` (issue 154), which the original does not send at the command (no milestone removes it). B's weapon 1750 comes from the tutorial skip `0x1111 {1}`, which gives the tutorial items of the class as the original does, so B's `0x1047`, its `0x1C06` to A and the `0x1C05` at 265 are compared without a seed. X14B's character number comes from the database sequence: a per-test `handles:` entry binds `chrregnum` of `0x1038`, `0x103A`, `0x103B`, `0x10D7` in the namespace `:character`. The test asserts that none of the GM command lines and their answers is deferred.

**Deferrals of `buy-equip-storage-sell`** (`test/replay/milestone3_test.exs`). The shared list `@entry` holds the map-entry entries of `idle_in_world` that this capture needs (`0x7032`, `0x7033`, `0x7034`, `fame` of `0x1038`, `0x441E`, `0x103D`, `exchangeable` of `0x10DE`, the mystery vault state, `param` of `0x1802`, `0x7005`, `0x700D`, `remain` of `0x105B`, the values of `0x1035`, `0x5826`, `0x10D9`, the `:mobs` entry); `from_notices/1`, `box_12/1` and `admin_levels/1` are those of `milestone2_test.exs`. The entries of this capture alone are by index:

| Entry | Milestone | Reason |
|---|---|---|
| `{:unsent, 44, [46]}` (`0x7C06`) | 2 | order race of the original, as in `idle_in_world`. No milestone removes it |
| `{:unsent, 48, [63, 64, 114, 115]}` (`0x581B`) | 10 | order race and the Kingdom Quest list, as in `idle_in_world` |
| `{:unsent, 54, [116]}` (`0x302C`) | 2 | order race: sent before the end of the `0x1803` burst, the original answers inside it. No milestone removes it |
| `{:payload, [14], UserLoginworldAck, [:avatars, :level]}`, `{:payload, [24], CharClientBaseCmd, …}` `:level`, `:hp`, `:sp`, `{:payload, [120], BatHpchangeCmd, :hp}`, `{:payload, [121], BatSpchangeCmd, :sp}` | 4 | the exception of ADR 0008 ("Setup functions"): the setup seeds the outcome of `&levelup 3` (level 8, HP 140, SP 165); these fields show the state before it (level 5, HP 28, SP 78). The mask at 14 covers the level of both characters of the list |
| `{:unsent, 148, [149 … 166, 168, 169, 170]}` (`&levelup 3`) | 4 | the same exception: the command and its packets (three times `0x240C`, `0x4810`, `0x105B`, `0x2446`, `0x106F`, `0xBC05`, then `0x1035`, `0x240E`, `0x240F`) |
| `{:absent, [101, 102, 117, 118]}`, `{:absent, [133]}` | 4 | abstates: `0x242A`, `0x2429` with their `0x1C18`, the reset `0x2428` |
| `{:absent, [134, 207, 208, 379, 380]}` (`0x1035`) | 4 | the late `0x1035` of the abstate reset and the once-a-minute ones; the built one at 119 stays |
| `{:absent, [183, 269, 277]}` (`0x1035`) | 4 | the `0x1035` after an equip or unequip |
| `{:absent, [138]}` (`0x106F`), `{:absent, [139]}` (`0xBC04`) | 4, 11 | fame and gamble coins after a purchase; `Zone.ShopTrade` does not send them |
| `{:absent, [128, 236, 324, 349]}` (`0x2402`), `{:absent, [130, 238, 326, 351]}` (`0x243D`) | 4 | the answer to the target select `0x2401` and the cease fire after an NPC click; the `0x2401` is sent as captured and dropped |
| `{:absent, [129, 350]}` (`0x4401`), `{:extra, ActNpcmenuopenReq}` | 5 | Blacksmith James: the original answers the click with the quest dialog, the rebuild with the NPC menu `0x201C`, which is dropped there; the client's `0x201D {1}` (131, 352) is sent and its `0x3C09` compared; the `0x201C` at 237 and 325 are compared |
| `{:absent, [172, 173, 176]}` (`0x4026`) | 6 | the answer to the UI state save `0x4025`; the `0x4025` is sent as captured and dropped |
| `{:payload, [241, 242, 243, 244], MenuOpenstorageCmd, :page}` | 3 | the rebuild sends the four `0x3C08` in page order 0 to 3, the capture has the order of the original's database answers (2, 3, 0, 1); the pages are empty, every other byte is compared. No milestone removes it |
| `{:absent, [261, 262, 264, 270]}` | 10 | the Kingdom Quest notices `0x581F`, `0x581D`, `0x5824` |
| `{:absent, [293]}` (`0x1C0E`) | 4 | handle 14204, an object never shown on this connection, as in `walk-run-portals` |

**Deferrals of `46_items-merge-buyback-refusals`** (`test/replay/milestone3_test.exs`): scenario 46 uses no stand-in modules; a packet without a module in `lib/proto/` is `:absent` by index, the indices found by opcode (`server/3`). Beyond the map-entry placeholders and the `:mobs` deferral (milestones 4 to 11, as in `idle_in_world`): `0x2011` at 93, the client address in the "From" notice (milestone 2, no milestone removes it); the order races `&adminlevel` 48 (99), `0x7C06` 42 (45), `0x581B` 46 (107 to 110, milestone 10), `0x302C` 118 (121) and `0x3020` 119 (120) (milestone 2); the abstates `0x242A`, `0x1C18`, `0x2429`, `0x2428` and every `0x1035` but 114 (milestone 4); the booth size at 91 (6); `0x9010` at 133 (9); the mushroom house `0x3001` at 111 and 134 (11); the Kingdom Quest `0x5825` and `0x581E` (10); the script message `0x2079` (11); the target select of six NPC clicks (178, 263, 588, 715, 825, 937) and `0x243D` cease fire (4); `0x1C0E` of object 14204 at 224, 624, 866 and the mob chat at 345 (4); the quest dialog of Blacksmith James at 267 with the extra `0x201C` (5); fame `0x106F` at 318 (4) and gamble coins `0xBC04` at 319 (11); the seven level refusals 358 to 371 with the extra `0x305A` (3, Z04-B2 fixed, no milestone removes it); three NPC appears at the sight border at 606, 694, 847 (2, no milestone removes it).

**Deferrals of `21_items-drop-split-storage-use-shop`** (`test/replay/milestone3_test.exs`; stand-in modules at the top of the file): the entry placeholders, the monsters and the abstates as in `idle_in_world` and scenario 14, the order races of both entries (`0x7C06`, `0x581B`, `&adminlevel`, B's `0x302C` and `0x3020`), the box 12 `0x1047`, every `0x1035` but the one of each entry burst, and the two NPC lists of B's entry (245, 247: the original's list borders count a monster). **Seeded** (exception of ADR 0008): `&levelup 25` (345) with its answers and `&fullpoint` (543) are unsent; level, HP and SP in `0x0C14` (19), `0x1038` (29), `0x240E` (125), `0x240F` (126) and the level in B's `0x1C07` (246) are deferred by index. **Combat** (milestone 4): the client's `0x2401`, `0x2408`, `0x242B`, `0x2432` and `0x2440` are unsent, their answers are stand-ins, the `0x240E` and `0x240F` of the fights (1876, 2620, 2695), the `0x1805` of the killed mobs and the mob chat are absent, and `order` of the five later `0x240E` is deferred. **HP for the potions:** `&sethp 632` is sent in place of `&staticdamage 1` (1578), of `&staticdamage` (2735) and of the `0x2401` at 3211; the third because the ring options raised max HP to 663 in the capture, so `hp` of the `0x240E` at 3362 is deferred too. **Rings:** the six packets that show a `SkullRing` (600, 604, 2843, 2854, 4367, 4373) are accepted whole: the captured rings rolled one random option, 3 bytes more than the rebuild's attribute. **Fixed original-server bugs:** the `0x300A` after `&getmoney` is absent (Z11-B32); the 19 buy-backs from 3552 on are refused in the capture with `0x3671` (P02-B31), in the rebuild the first works and its `0x1033`, `0x3001` and `0x305D` are dropped as `:extra`, the `error` of the 19 `0x305A` and the `cen` of the two later `0x1033` (18 less) are deferred by index. **Order:** the four `0x3C08` (3017 to 3020) are accepted whole (the capture has pages 1, 2, 3, 0, the rebuild 0, 1, 2, 3); the `0x1805` of the last pick-up comes before `0x300A` in the capture (4396 absent, the rebuild's dropped as `:extra`). **Blacksmith James:** the quest dialog `0x4401` is absent (milestone 5) and the rebuild's `0x201C` is dropped as `:extra`; the client's `0x201D {1}` and the shop `0x3C09` are compared. **Sight border:** B's run at 208 s brings one NPC appear the capture does not have (`:extra`), the original shows one NPC twice (3204 absent), and B's direction (3087) and A's position (3090) in the two later appears are deferred. **Masks of the test:** `x` and `y` of `0x1C0A` (the ground spot is the dropper's server position, or a random point of the next ring) and the mover positions of scenario 45. The account storage content is not seeded. The test asserts with `Replay.assert_sent/3` that no client packet of a milestone 3 opcode is unsent or replaced.

**Deferrals of `53_items-bound-storage-arrange-equip-briefs`** (`test/replay/milestone3_test.exs`; stand-in modules at the top of the file): the entry placeholders, the monsters and the abstates as in scenario 21 (`@scenario21_entry`); the number in brackets is the milestone. **Computed from the transcript:** the "From" notices (2), the box 12 `0x1047` (11), every `0x1035` of a Zone connection but the first behind each `0x1803` (4), the order races `&adminlevel`, `0x302C` and `0x3020` (2) and the first `0x581B` of each WorldManager connection with its `0x581C` (10; the sixteen later `0x581B`, one per `&linkto`, are unsent), the two NPC lists around the player list `0x1C07` of an entry (4: the original's list borders count monsters), the `0x2013` inside an arrival's `0x1803` burst (4, cause not reconstructed), and every move, stop and delete of a handle that a `0x1C08` shows as a monster (4: the P02-B27 storm between `&dimension 1` and `&dimension 0` deletes and shows the monsters again on every step, so the `:mobs` deferral alone loses track of them). **By opcode:** `0x581F` and `0x5824` (10), the spam filter row `0x0845` after each map login of A (6), the mob chat `0x2002` (4); stand-ins for `0x112C` (9), `0x1C18`, `0x1C19`, `0x2427`, `0x2402`, `0x243D` (4), `0x4401` (5), `0x581D` (10) and `0x2079` (11). `0x2401` and `0x2408` are sent as captured. **The quest dialogs:** Storage Keeper Raina (134, 289) and Blacksmith James (453) answer the click with `0x4401` in the capture; the rebuild's `0x201C` is an `:extra` (5), the client's `0x201D {1}` is sent, the storage pages and the shop are compared. **B's first map login:** the booth size at 994 (6), `0x9010` at 1048 (9), the mushroom house `0x3001` at 1016 and 1049 (11; the setup seeds the house). **The five kicks** (issue 167, point 12; no milestone removes it): `&linkto` onto blocked ground at 1156, 1326, 1546, 1853, 2739 unsent, `0x0C17 {0x685}` absent, the Zone connection closed by `close_after:` at its last played packet; the close causes the first of the original's two `0x1805` to A, the second is absent (at 1853 both: B stood out of A's sight). The later character lists of B (1189, 1352, 1572, 1884, 2779) show the map and position the original writes into `sKQMapName` and `nKQCoord` at every logout (10). **Positions** (2, no milestone removes it; the original handled a stop up to 45 ms after its capture line): the position a session saved, in `0x1038`, `0x1802` and `0x1C06` of the next login (1 to 2 units); A's standing position 7238 / 8952 against the rebuild's 7233 / 8950 in `0x1C06` (1053) and in B's entry lists; B's position at the tick that brings it into A's sight (1055); B's direction after a short move (4914); the ground spot of `0x1C0A` and `0x1C0B` and the `from` of the move relays (masks, as in scenario 21). Two NPC appears at the sight border (155, 541), `0x1C0E` of object 14204 (4), the `0x300A` after `&getmoney` at 515 (Z11-B32 fixed). **Ground items:** the pick-up bit of `0x1C0B` at 3050 (Z18-B16 fixed: the rebuild sends the bit of the entering player; B's three `0x3009` are sent as captured and `0x300A {0x345}` is compared). **`&dimension`** (3722, 4561): the packets of the dimension exchange are `:extra` (`0x1C0E`, `0x1C06`, `0x1C08`, and `0x201A` behind an appear; issue 154), the three expected differences of P02-B27 for ground items (`0x1805 {10505}` to B at `&dimension 1` and `0x1C0A {10505}` at `&dimension 0` are `:added` to 3722 and 4561 and compared; the re-broadcast to B at 4560 is absent, and the quiet check before 4561 fails on a `0x1C0A` the rebuild sends B while it is away; `test/drop_test.exs` checks the exchange as well), and B's two `0x1C01` about monsters (4564, 4575) are unsent. **Differences no decision covers**, deferred by index and named in the PR: the direction after a `&linkto` inside the map (4929, 5117, 5299: the original shows 90, the rebuild keeps the direction); the `0x1805` of a `&linkto` to a player who was never shown the linker (1787, 2011, 2078, 2147, 2213, 2281, 3007); A's brief after two equips with direction 90 and emote frame 0 (5283, tracked by #256); the HP change counter of the `0x240E` of an entry burst after a `&linkto`, which the original counts on (16 packets, milestone 4).

**Monsters.** `appear` (`{module, handle_path, mob_id_path}`, `0x1C08`) names the packets that show an object: its mob id (little-endian) goes to `npc?.(map_name, mob_id)`; an NPC stays, anything else is taken out and its handle is excluded. `lists` (`{module, array, handle_field, mob_id_field, max}`, `0x1C09`) does the same per element: the NPC elements stay and the count is rewritten; a list left with no element is taken out. Then a run of consecutive kept list packets of one connection (same opcode) has its elements concatenated and split again into lists of at most `max`: chunk *i* takes the place (index, time, scope) of packet *i* of the run, run packets left without a chunk are taken out. The reason: the original fills a list with NPCs and monsters, the rebuild only with NPCs, so the list borders differ until milestone 4 (in `idle_in_world` the captured lists of 28 and 7, 6 of them monsters, become 28 and 1). `gone` (`0x1C0E`) of an excluded handle is taken out and ends the exclusion. `about` (`{module, handle_path}`) names the packets of either direction that carry a handle: one with an excluded handle is taken out. The excluded handles are kept per connection (each client gets its own appear and `gone`) and are cleared when the map of the connection changes.

## Replay cuts

`stop: {:cut, seconds, reason}` plays only the lines before `seconds` after the `start` of the Transcript (the relative time of `docs/protocol/capture-validation.md`); lines at or after it are not played. The reason is a non-empty text of one line, else `ArgumentError`. A Replay cut ends a replay where the capture continues with something the rebuild cannot do yet (a map reset, a long idle); what lies behind a cut gets a hand-written test.

## Handle map

A handle is `{packet_module, path, namespace, reason}`: a value the server picks anew in each run (identifiers, object handles, session values). In a server packet, the first time a captured value is seen it is bound to the received value; later the received value must equal the bound one, and one received value cannot belong to two captured values. A violation is a `:handle` failure. In a client packet the captured value is replaced by the bound one; a captured value that was never bound is a `:handle` failure. `Replay.Masks.handles/0` is the global list: the login token (`:login_token`, `0x0C34` and `0x0C37`), the world key (`:world_key`: `validate` of `0x0C0C` and of the client's `0x0C0F`, so the client logs in to WorldManager with the key of this run; on a refusal the rebuild's zero key is bound to the uninitialised bytes of the capture, P02-B23) the `worldmanager` session handle of `0x0C14`, the `wm_handle` of `0x180A` and the `wm_handle` the client sends back in `0x1801` (`:wm_session`), the object handle of `0x1802`, of the briefs `0x1C02` to `0x1C05` and of the sight packets `0x1C01` (both handles), `0x1C06` to `0x1C09` (through the arrays), `0x1C0E`, `0x1805`, the moves `0x2018`, `0x201A` and `0x2013`, the NPC handle of `0x200A` and of `0x3C01`, and the actions `0x2021`, `0x2023`, `0x2025` and `0x2009` (`:object`) and the `player` of the soul stone broadcasts `0x500B` and `0x500C` (`:object`) and the `chrregnum` of the AVATAR in `0x1406` (`:character`, the id comes from the database sequence). `TestClock.local_time/1` is UTC+1, the zone of all captures. `TestClock` also keeps timers: `Clock.send_after/3` stores one, and `TestClock.set/1` fires those that fall due, in due order, each one handled by its receiver before the next (a receiver that schedules a new timer while handling one is seen by the same loop).

The namespace `:object` is bound per map: the map of a connection is the captured value of a map name field (`Replay.Masks.map_names/0`, which holds the `map` of `0x1038`, plus `map_names:`; a trailing NUL is trimmed; `nil` before the first one), and every other namespace is global. Connections on the same map share one scope (two clients in sight of each other see the same objects), connections on different maps do not. `0xFFFF` in a 2-byte `:object` field means "no object": it is not bound on either side, a captured `ffff` must be received as `ffff` (else a `:handle` failure), and a client `ffff` is sent as it is.

**Ground items.** The handles of ground items are object handles in `:object`, per map, shared by both clients: the `handle` and the dropper handle `drop_mob_handle` (the player or mob that dropped the item) of `0x1C0A`, both through the array of `0x1C0B`, the `handle` of the client's `0x3009` (the client sends back the handle of a ground item it was shown; one never shown is a `:handle` failure) and the `handle` of `0x1805`. `0x1C0A`, `0x1C0B`, `0x3009` and `0x300A` are defined in `lib/proto/`; the `handle` of `0x300A` is a handle too (`0xFFFF` except in a `0x34B` refusal, which carries the requested one). Item keys have no entry: no client packet carries one, the item packets hold `{itemid, attr}` only. The buy-back handle of `0x305C` has none either: it counts from 0 in sale order and is compared exactly.

## Setup functions

`Replay.Setups` has one function per capture. It builds the state the capture starts from, with public `Persistence` operations where one exists, a test-only factory otherwise, never a database dump. Each one empties the accounts table and creates the account `admin` (the client sends the MD5 text of the password, as in every transcript). `login_logout/0` and `create_char/0` also create the character "Test1235" of their capture, `login_heartbeat_refusals_delete/0` the characters "Test1235" and "Test2" (through `Factory`, the test-only inserts of characters and equipped items in `test/support/factory.ex`), `idle_in_world/0` "Test1235" with the stored values of the captured `0x1038`, `walk_run_portals/0` "Test1235" with the stored values of its `0x0C14` and `0x1038`, `session_loss_kicks_char_select/0` the three characters of the first `0x0C14` of scenario 38 ("Test1235" with the stored values of its first `0x1038`), `walk_sit_emote/0` the four characters of `admin` and the two of `testaccountB` that the `0x0C14` lists of scenario 45 show ("X45A" and "X45B" with the stored values of their `0x1038`), `second_client_in_sight/0` the three characters of `admin` of scenario 14; later issues add more. The characters of these five that enter the world get their items from the `0x1047` of their login burst (`Replay.Items.from_burst/3`); the others keep their equipped items from `Factory.item/3`. Every test that empties the accounts table does it with `TestSessions.empty_accounts/0`, which first waits until no session is left (`TestSessions.wait_none/0`); `test/test_sessions_test.exs` fails when the statement stands anywhere else. `empty_accounts/0` also empties `game_log`: the game log has no foreign key, and a later test's character can get the id of an earlier one (on PostgreSQL `Factory.character/2` sets the id sequence to the highest id present, so ids start low again after a setup with explicit ids), so a test that reads `game_log` by character id would otherwise see rows of another test. A Zone connection of the test before saves while it ends: the factories reuse character ids, so a late save would overwrite the next test's character, and a save after the delete writes `save at leave failed: ..., character not found` into the output of the next test. `wait_none/0` looks at the test VM and at the nodes of the topology: the players of `TestDriver.endpoints/0` are in the test VM also under `PINATA_TEST_TOPOLOGY=multi`, the replay connects to the peers. A test with its own `TestPeers` also waits on them with `wait_none/1`. A test whose closing writes a line it must capture closes its connections and calls `TestSessions.wait_none()` inside the `TestLog.capture/1`.

**Item setups.** Five functions build item instances and cen through `Factory`:

| Function | Capture | Items from |
|---|---|---|
| `items_drop_split_storage_use_shop/0` | `26_11_15_21_items-drop-split-storage-use-shop` (two clients) | the `0x1047` of the login bursts of `Test2` (`zone#1`) and `X14B` (`zone#2`) |
| `expired_item/0` | `26_11_15_21c_expired-item` | the `0x1047` of the login burst of `Test1235` (31 instances, the equipped weapon among them) |
| `items_merge_buyback_refusals/0` | `26_11_16_46_items-merge-buyback-refusals` | the snapshot "after prep" of its `-db.txt` in the reconstruction, with the attributes of the burst of `X46A` |
| `items_bound_storage_arrange_equip_briefs/0` | `26_12_04_53_items-bound-storage-arrange-equip-briefs` (two clients) | the snapshot "after s22" of its `-db.txt`, with the attributes of the bursts of `X53A` (`zone#1`) and `X53B` (`zone#2`) |
| `buy_equip_storage_sell/0` | `26_11_15_buy-equip-storage-sell` | the `0x1047` of the login burst of `Test2` |

`Replay.Items.storage_pages_in_order/1` puts the payloads of each run of consecutive server `0x3C08` lines of one connection into page order: the original sends the four pages of a storage opening in the order of its database answers, the rebuild in page order 0 to 3. Indices, times and every other line stay, and all pages stay compared byte for byte. Every item replay reads its transcript through it.

The files of scenario 21 in the reconstruction are of the wrong character and are not used. `Replay.Items.from_burst(transcript, conn, owner)` reads the seeds of every server `0x1047` of one connection (a Zone connection is one map entry, so its name selects one burst; the Transcript is read at run time); each record `<<datasize, location::little-16, item_id::little-16, attr>>` gives box (`location >>> 10`), slot (`location &&& 0x3FF`), item ID, the attribute bytes and the lot (from the attribute by item class: class 0 a `u8`, classes 1 and 3 a `u16`, class 2 a `u32`, every other item 1). A snapshot is written out in the setup as rows `{owner, box, slot, item_id, lot}`; `Replay.Items.with_attrs(rows, burst)` gives each row the attribute of the burst seed of the same cell, or `nil` (the item's default attributes) when the burst does not show it, and raises when the burst has another item there.

`Factory.item_instance(seed, clock \\ Clock)` takes a seed `%{owner: {:character, id} | {:account, id}, box, slot, item_id, lot, attr}`, `attr` the attribute as on the wire or `nil` (the default of the item's class), and stores a row of `item_instances` with the seed's lot and the stored form of the attribute (`Proto.Packets.ItemAttr.to_stored/1`; the end time converted from server-local time to UTC `expires_at` with `clock.local_time/1`); it returns `:stored`. A replay setup passes `TestClock`, the clock of every replay (UTC+1, as the captures were recorded), so the stored `expires_at` does not depend on the time zone of the host; a test over real sockets without the replay harness keeps the default `Clock`. A character's instance takes the character's world and account; an instance of the account storage (box 6) is stored in the seed's `world_id` (default 0) without a character. The storage cen is a row of `account_storages`: `Factory.put_storage_cen(account_id, cen, world_id \\ 0)` inserts or replaces it and `Factory.storage_cen(account_id, world_id \\ 0)` reads it (0 without a row); the four item setups seed the storage cen 0. `Factory.item_instances(owner)` returns `{box, slot, item_id, lot}` in box and slot order (for an account its rows of world 0 without a character), `Factory.item_attr(owner, box, slot, clock \\ Clock)` the wire attribute of the stored row (`ItemAttr.from_stored/2`, then `encode/1`; it raises when the attribute does not encode), `Factory.cen(character_id)` the cen of a character. The replay tests of `expired_item/0` and `buy_equip_storage_sell/0` check that the stored rows give back the seeded wire bytes.

**Upgrade tests.** `test/persistence/migrations_test.exs` has one test per published version (ADR 0010): it migrates a database to the last migration of that version, inserts an account, a character and two rows of the old table `items`, upgrades, and checks the copied `item_instances` rows (ascending keys, `attributes` empty), that `items` is gone and that the new table `account_storages` is empty, takes one row per world and account and refuses a second. On SQLite the database is a fresh file, the application start upgrades it and the test also reads the character and its equipment through `Persistence`. On PostgreSQL the shared test database is already migrated, so the test creates the scratch database `pinata_upgrade_test`, upgrades it with the migrator alone, and drops it again.

**The exception of ADR 0008, "Starting state".** A setup may seed the outcome of something that precedes every compared item packet: `Test2` of scenario 21 with level 33, HP 633 and SP 738 (after `&levelup 25` and `&fullpoint`; the capture starts at level 8), `Test2` of the shop capture with level 8, HP 140 and SP 165 (after `&levelup 3`; start level 5), and the mushroom house 31000 in box 12 slot 0 of `X46A` (scenario 46) and `X53B` (scenario 53), which the original creates at a first map login and which their first burst does not show. The replay test leaves the cause unsent and defers the fields that show the earlier state by index.

## Database state after a transcript

`Replay.Items.assert_database(expected)` compares the database with a list written in the test: `expected` is `[cen: [{character_id, amount}], storage_cen: [{account_id, amount}], items: [{owner, [{box, slot, item_id, lot}]}]]` (every key optional). It first waits until no session is left (`TestSessions.wait_none/0`: a Zone connection saves while it ends), then compares the cen of every listed character, the storage cen of every listed account (`storage cen of account 3: expected 40, got 0`) and, for every listed owner, the complete set of its instances, so a row too many fails as well as a missing one. A non-stackable item (lot `NULL` in a snapshot of the reconstruction) is written with lot 1. On a difference it fails the test with one line per difference (`cen of character 11: expected 89435, got 1000`, `{:character, 11} missing: {9, 1, 3500, 50}`, `{:character, 11} unexpected: {9, 1, 3500, 40}`). The replay tests of scenarios 46 and 53 use it for the "after logout" snapshots of their `-db.txt`.

## Topology

`PINATA_TEST_TOPOLOGY` selects where the replay connects; `Replay.Topology.start/0` reads it once from `test_helper.exs` (after the support files are compiled, before `ExUnit.start/0`) and keeps the result in `persistent_term`. `single` (default) uses the application `test_helper.exs` starts, on the ports of `TestPorts.app()`. `multi` starts `TestPeers.start()`: Login, WorldManager and Zone each on a `:peer` node, client ports from `TestPorts` (see Ports); the peers stop at exit. Another value raises. The test VM still runs its own application in `multi`, but nothing connects to it.

`Replay.Topology.call(part, module, function, args)` (`part` is `:login`, `:wm` or `:zone`) runs a call in this VM for `single` and on the peer for `multi`; a test that reaches into the server (the "world closed" and "world full" tests of `milestone1_test.exs`) goes through it. `Replay.Topology.all/3` calls in this VM and on every peer; the harness sets the clock source and the `TestClock` time that way, because each node has its own clock. The world-select port of the capture (9110) cannot match a port from the operating system, so `Replay` masks `port` of `UserWorldselectAck` for any WorldManager endpoint other than 9110.

The topology runs on any database (the peers use the `DATABASE_URL` of the test VM; SQLite is a file shared by all VMs; `Settings` refuses SQLite in multi-node mode, so `test_helper.exs` and `TestPeers` set `config :pinata, :sqlite_in_multi_node, true`, which nothing else may set). CI runs the whole suite once single-node on SQLite (job `check`) and once `multi` on PostgreSQL (job `test-postgres`). The variable is for tests only, so it is not in the user documentation.

## Adding a replay test

1. Convert the Capture to a Transcript (above) and review it.
2. Add or extend its function in `Replay.Setups`.
3. Write the test: call the setup function, `Replay.Transcript.read!/1` the file, `Replay.assert_replay/2` with `stop:` and `endpoints: Replay.Topology.endpoints()`. See `test/replay/milestone1_test.exs`. For an item replay see `test/replay/milestone3_test.exs`.
4. Mask every field the server cannot reproduce, each with a reason (global list for a field of the packet itself, `masks:` for one test).
5. Defer what a later milestone builds with a Deferral (`deferrals:`, milestone and reason), and end the replay with a Replay cut where the capture continues with something the rebuild cannot do yet.
6. Assert with `Replay.assert_sent/3` that no client packet of the milestone's opcodes is left unsent or replaced by a Deferral.
7. Where the capture has a database snapshot after it, compare it with `Replay.Items.assert_database/1`.

## Peer nodes

`TestPeers.start()` (`test/support/test_peers.ex`) starts three `:peer` nodes: `PINATA_PARTS=login`, `world_manager` and `zone`, each on a client port from `TestPorts.free/1`, chosen after the three peer VMs have booted and before `:pinata` starts on them (Login, WorldManager, Zone in that order). They share one settings file (`pinata-peers-<os pid>-<unique integer>.toml`), the database of the test VM, and the cookie; Login and Zone are connected to the WorldManager node, not to the test VM, so the control connection is standard I/O. The result holds the peer pids (`login`, `wm`, `zone`), the ports (`login_port`, `wm_port`, `zone_port`) and `nodes` (the node names). `TestClock` is loaded on all peers so a test can move their clocks. `test/world_manager/hand_off_test.exs` runs every test in both topologies: `:single` (the application of the test VM, `TestPorts.app()`) and `:peers` (its own `TestPeers`). `start/0` returns only when the Zone peer has joined the WorldManager peer (the map table answers for `"Rou"`). The peers have no `cluster.nodes`, so they are multi-node nodes and run `Cluster.DataDigest`.

One multi-mode run on SQLite once failed with "Ecto repo Persistence.Repo.SQLite not started" in every test after one point; it could not be reproduced (20 repeated runs). That error means the application of the test VM was stopped. `test/start_test.exs` and `test/persistence/migrations_test.exs` stop it and start it again in `on_exit`; if that start fails, the rest of the run fails. When it happens again, the first failure of the run settles the cause: it shows the reason `Application.start/1` returned.

## Digest test

`test/cluster/data_digest_test.exs` starts peers, then a real node (Zone port from `TestPorts.free(1)`) (`elixir --name ... -e`, the code paths of the test VM, `PINATA_PARTS=zone`, `cluster.nodes` naming the WorldManager peer) with a data directory that differs. It asserts exit status 1, the message and both digests in the output, and that the WorldManager peer is still alive. The log level of the WorldManager peer is set to `:none`, so its expected refusal error does not show in the test output. The node halts itself with status 3 after 30 seconds if it is never refused. The differing directory holds only the tables of `Zone.game_data/0`, copied from the test data directory, and one extra file.

## Asserting server log lines

The test VM logs at `:warning` (the test settings file sets `log.level`), so tests stay quiet. A test that asserts on an `info` or `debug` line captures with `TestLog.capture/1` (`test/support/test_log.ex`): it raises the level to `:debug` for the captured function and restores `:warning` afterwards, and the module is `async: false`. Assert level, part and reason on the captured line in one match, for example `log =~ "[warning] Net: connection closed: packet rate exceeded, peer 127.0.0.1:"`; the line of a server-side close is written before the socket is closed, so it is in the capture once the client has seen the close. A line that goes with an answer on a connection that stays open is a `{:log, ...}` effect before the `{:send, ...}` effect, so it is in the capture once the client has read the answer (`WorldManager.Handler`, the `0x145` refusals of `0x1001`; `Zone.Link`, the map change line before `0x19C1`, `0x180A` and `0x1809`). A flow module tested directly writes its lines through `TestFlow.run/1` as `Zone: <message>, peer flow-test` (`test/zone/link_test.exs`). The level is raised for the whole VM, so the capture also holds lines of other processes, such as a connection of an earlier test that is still closing: a test that asserts a line is absent names its part and subject (`refute log =~ "Login: world 77"`), never `== ""` or a bare level. Lines of the peer nodes cannot be captured in the test VM; assert them on a listener started in the test VM. A socket test whose test clients see each other, or see stub players that an `on_exit` takes out, ends them with `TestDriver.leave!/2` as its last step: when every socket closes at once at the exit of the test process, a connection that gets the leave of another player after its own client closed writes `Zone: connection closed: send failed` at `warning` after the capture, or on a peer node where no capture reaches.

## Smoke test

`test/support/smoke.exs` is a script, not an ExUnit test (`test_helper.exs` loads only `support/**/*.ex`). Its one argument is the Login port. It plays login, world select and the character list against `127.0.0.1` with `TestClient`, as the account `smoke` with the password `smoke-password`: Login on the given port, WorldManager on the port of the world-select answer. It retries up to 15 times 2 seconds apart (the nodes need a moment to start and connect) and exits with status 1 when the last try fails. Two CI jobs run it with the Login port 9010:

- `compose-smoke` (Linux) against the Docker Compose example. `compose.yaml` names the published image `ghcr.io/wbpascal/pinata:<version>`, so the job first builds the current commit under exactly that name (taken from `compose.yaml`), and Compose pulls nothing. Locally, with a data directory in `data` (the tag is the one in `compose.yaml`):

  ```
  docker build -t ghcr.io/wbpascal/pinata:0.2.0 .
  docker compose up -d
  printf 'smoke-password\n' | docker compose exec -T login /app/bin/pinata eval 'Persistence.Release.create_account("smoke")'
  MIX_ENV=test mix run --no-start test/support/smoke.exs 9010
  docker compose down -v
  ```

- `windows-smoke` against a release built on Windows in single-node mode with SQLite (see "Windows").

The job `otel-smoke` (Linux) runs the release with OpenTelemetry ([`telemetry.md`](telemetry.md)). With export off and `OTEL_TRACES_EXPORTER=otlp` set it checks with the script `test/support/otel_apps.exs` that the three OpenTelemetry applications run, that `Pinata.Figures.print()` answers and that the node output has no line containing `OTLP`, `opentelemetry` or `CA(s)`. Then it starts an OpenTelemetry Collector container (`otel/opentelemetry-collector`, configuration `test/support/otel-collector.yaml`, debug exporter), starts the release with `telemetry.otlp_enabled = true` and `trace_ratio = 1.0`, runs the smoke script, enters one map with the script `test/support/otel_enter.exs` so that it ticks, flushes both providers and waits until the Collector log holds the span `pinata.packet` and the metrics `pinata.packet.duration` and `pinata.tick.duration`. The job runs both scripts with `bin/pinata rpc "Code.eval_file(…)"`, and `test/workflow_test.exs` loads both, so a change to `Zone.Player` or `Zone.MapInstance.enter/2` fails `mix check`; the same test compares the job names of `server.yml` with the table "CI jobs" in `AGENTS.md`. Locally, after `MIX_ENV=prod mix release`, with the data directory in `data`, run the commands of the job's steps with `R=_build/prod/rel/pinata` and a temporary directory for `$RUNNER_TEMP`; afterwards remove `data`, `otel.toml` and the container (`docker rm -f otelcol`).

The job `load-smoke` (Linux) starts the release in single-node mode and runs `mix pinata.load` with 50 players for 10 s; it fails when a player does not reach the world, disconnects or crashes, or the node writes an `error` line. `test/load_test.exs` runs the same code (`Load.run/1`) against the test application. See [`load-run.md`](load-run.md), "CI smoke run".

`test/compose_doc_test.exs` checks that `docs/user/multi-node.md` contains `compose.yaml` and `compose.toml` verbatim.

## Changelog step

The `changelog` job of `.github/workflows/server.yml` runs on pull requests only. It passes when the PR adds at least one line to `CHANGELOG.md` (the diff between the merge commit and its first parent, the base) or when the PR description has a line starting with `Changelog: none`; it checks nothing else (the rest is the changelog checklist of `AGENTS.md`). The description reaches `.github/scripts/changelog-check.sh` only through the environment variable `PR_BODY`. The workflow also runs on `edited`, so a description edited after a failed step runs it again; every job runs then, so that no skipped job stands in for an earlier failure of the same commit. The job first runs `.github/scripts/changelog-check-test.sh`, which tries the script in a throw-away repository: no line and no `Changelog: none` fails, `Changelog: none` in the middle of a line fails, the line (also with CRLF line ends, as GitHub stores a description) passes, an added changelog line passes, a description of about 60,000 characters whose first line is `Changelog: none` passes (20 times, as the failure it guards against, a SIGPIPE under `pipefail`, is a race), and shell syntax in the description is not run.

## Release workflow

`.github/workflows/release.yml` publishes a version (terms in `GLOSSARY.md`). It runs on a pushed tag `v*` and by hand (`workflow_dispatch`); a manual run does everything except publish. Its jobs:

- `consistency`: `elixir test/support/release_check.exs <out dir> [<tag>]` (needs only Elixir). The version is the one in `mix.exs`; the job fails when the image tag in `compose.yaml` (`ghcr.io/wbpascal/pinata:<tag>`) differs from it. On a tag run it also fails when the tag is not `v<version>`, when the root `CHANGELOG.md` has no `## <version> ...` section, or when that section's heading ends in `(unreleased)`. It writes the release text: the title is the section heading without `## ` and the unreleased mark, the body the section's text up to the next `## ` heading, verbatim. A manual run writes that text into the job summary. The logic is `ReleaseCheck` (`test/support/release_check.ex`); `test/release_check_test.exs` runs it under `mix check` with every failure case, the last section, and a heading with the same leading digits (`0.1.0` and `0.1.01`), and checks the repository's own files.
- `archive`, one leg per platform, each on its own pinned runner and built natively: Linux x86_64 (`ubuntu-24.04`), Linux arm64 (`ubuntu-24.04-arm`), macOS arm64 (`macos-15`), Windows x86_64 (`windows-2025`). It runs `mix deps.get` and `MIX_ENV=prod mix release`, copies the release to `pinata-<version>/` and packs it as `pinata-<version>-<os>-<cpu>.tar.gz` (`.zip` on Windows, with 7-Zip), and keeps it as a workflow artifact. Then it smoke-tests the packed archive, not `_build`: unpacks it into an empty directory, checks the single top-level directory (and on Linux and macOS that `bin/pinata` is executable), imports the 2016 `9Data` set (Git LFS) with the release's `eval` into a separate working directory, starts the node in single-node mode with SQLite (`bin/pinata start` in the background), waits for port 9010, creates the account `smoke` with `eval` and a piped password, runs `test/support/smoke.exs 9010` and stops the node with `bin/pinata stop`. On Windows the start, account and stop steps are those of `windows-smoke`.
- `image`, one leg per CPU on its native runner (`ubuntu-24.04` for amd64, `ubuntu-24.04-arm` for arm64): builds `Dockerfile` as `ghcr.io/wbpascal/pinata:<version>` with the label `org.opencontainers.image.source` (it links the package to the repository), smoke-tests it through the Compose example as `compose-smoke` does, and keeps it as an artifact (`docker save`).
- `publish`, tag runs only, the last job and the only one with `contents: write` and `packages: write`. Its `needs` are `consistency`, `archive` and `image`, so it does not run when any of the six smoke tests (four archives, two images) fails. It pushes both images and joins them under the tags `<version>` and `latest` (`docker buildx imagetools create`); `latest` moves only when the index for both CPUs exists. Then it creates the GitHub release for the tag, published directly: the title and body from the changelog section, and six assets, the four archives, `compose.yaml` and `compose.toml`. Before this job nothing is pushed to the registry and no GitHub release exists.

## Windows

Windows is supported in single-node mode with SQLite ([`install.md`](../user/install.md), section "Windows"). Two CI jobs in `.github/workflows/server.yml` run on a pinned Windows runner (`windows-2025`), with the same triggers as the Linux jobs:

- `check-windows`: pulls the `9Data` LFS files and runs `mix deps.get`, `mix check` and `mix deps.audit`, with its own Dialyzer PLT cache. It runs on SQLite in single-node topology only; PostgreSQL and the multi-node topology stay with `test-postgres` on Linux.
- `windows-smoke`: builds the release (`MIX_ENV=prod mix release`), imports the 2016 `9Data` set given as a backslash path with `bin\pinata eval`, starts the node with `bin\pinata start` in the background, creates the account `smoke` with `bin\pinata eval`, runs `test/support/smoke.exs 9010` and stops the node with `bin\pinata stop`.

The checkout is LF on every platform: `.gitattributes` sets `* text=auto eol=lf`, and `original-data/** -text` keeps the original data byte-identical. The transcript reader and the generated-file comparisons rely on LF.

Two tags exclude tests where they cannot work; `test_helper.exs` decides and prints the reason:

| Tag | Excluded when | Tests |
|---|---|---|
| `:symlink` | creating a probe symlink fails: Windows without the symlink privilege (Developer Mode off, shell not elevated) | `test/game_data/import_test.exs` "symlinks in the source are not followed", `test/game_data/game_data_test.exs` "does not enter symlinked directories" |
| `:unix_file_modes` | always on Windows: `File.chmod/2` does not take away the read right there | `test/game_data/import_test.exs` "an unreadable file in the source fails the import" |

GitHub's Windows runners run elevated, so the `:symlink` tests run in `check-windows`.

`test/game_data/import_test.exs` "a source path with backslashes or pattern characters imports the same files" runs on every platform: on Windows it gives the source as a backslash path, elsewhere the folder name holds a backslash; both, and `[` or `{`, used to be read as wildcard syntax.

## Limits

- Connections are closed at the end of the replay, or after the packets listed in `close_after:`.
- The endpoint comes from the connection kind, not from the address the server sends.
- A `bits` field masks its whole byte.
- Two world-select refusals with status 0 in one replay fail the handle map: both captured keys are uninitialised memory and both would bind to the rebuild's zero key. No transcript has two.
- The handle map has no sentinel values and random game values are not handled.
