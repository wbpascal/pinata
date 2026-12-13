# Protocol

The `Proto` boundary holds the client protocol as pure code: no sockets and no processes. Reasons and rules: [ADR 0007](../adr/0007-packet-definitions-declarative-macro.md). Wire facts: [`docs/protocol/README.md`](https://github.com/wbpascal/pinata-re/blob/master/docs/protocol/README.md) section 1. Defined packets: [`packets.md`](packets.md).

## Chains

- Receive: `Proto.Framing.split/1`, then `Proto.Cipher.crypt/2` on the body, then `Proto.decode/1`.
- Send: `Proto.encode/1`, then `Proto.Framing.frame/1`. Server to client is not encrypted.

`Net.Connection` chains them, see [`processes.md`](processes.md).

## Framing

A body under 256 bytes has a one-byte length. A longer body has a zero byte, then the length as u16 little-endian. `split/1` returns `{:ok, body, rest}` or `:more` for an incomplete buffer and never rejects a length. A body shorter than 2 bytes is returned as is, and `Proto.decode/1` answers `{:error, :bad_size}`. The caller still runs the cipher over every body so the index stays in step. `frame/1` returns `{:error, :too_large}` for a body of 0x1FFE bytes or more.

## Cipher

Client to server only, over the whole body (opcode and payload), not the length prefix. The index starts at `seed % 499` (`Proto.Cipher.new/1`), advances one per byte across packets and wraps to 0 after 498. `crypt/2` returns the result and the next index; it both encrypts and decrypts.

## Packet definitions

`use Proto.Packet, opcode: 0x....` (no opcode for a nested struct), then:

- `field :name, :u8 | :u16 | :u32 | :u64 | :i8 | :i16 | :i32`
- `field :name, {:char, n}`, `{:bytes, n}`, `{:u16s, n}`, or a nested struct module
- `field :name, {:counted, :u8}`: a byte string after its u8 length; the last entry, or followed only by a `:records` field
- `field :name, {:records, :count, n}`: `count × n` opaque bytes, where `count` is an earlier integer field of the same packet; the last entry
- `bits [a: 1, b: 5, c: 2]`: one byte, most significant bit first
- `array :name, Module, count: :u8`: the last entry

Rules: a `char[n]` is cut at its first NUL on decode and zero-padded on encode (bytes after the NUL are lost); lengths are strict, any other size is `:bad_size`; an array count and the length of a counted field are not struct fields. The count of a `:records` field is an ordinary struct field which the encoder writes as given (the caller keeps both consistent). Fields after a variable-sized entry have no usable `layout` offset. Field names are hand-picked snake_case, with the official name in a comment when it differs.

## Adding a packet

1. A module in `lib/proto/packets/<dept>.ex`.
2. A line in `Proto.Packets`.
3. `mix pinata.packets_doc`; `mix check` fails while `packets.md` is stale.
4. A round-trip test with a captured payload.

## Item attributes

`Proto.Packets.ItemAttr` holds the attribute of an item instance: the bytes behind the item ID of an item record (`0x1047`, `0x3C08`) and of the `{itemid, attr}` of the client packets. It is not a packet (no opcode, no line in `Proto.Packets`, not in `packets.md`); its binary patterns are written by hand. The wire layout depends only on the `ItemInfo` class. `default/1` is the attribute of a fresh instance of a class, `decode/2` takes exactly one attribute (any other size, an invalid end time or a `bound` other than 0 or 1 is `:error`), `encode/1` writes it, `item/2` is `<<item_id::little-16, encode(attr)::binary>>`, `to_stored/1` and `from_stored/2` convert to and from the stored form. All integers are little-endian; defaults in brackets where not 0, false, empty.

| Struct | Classes | Wire |
|---|---|---|
| `Lot` | `bytelot recallscroll upsource upred upblue feed upgold noeffect enchant` (u8), `wordlot questitem kqstep activeskill` (u16), `dwrdlot` (u32) | `lot` [1] |
| `Amount` | `amount` | `amount: u32` |
| `Timed` | `houseskin actionitem` | `end_time` |
| `Costume` | `cosweapon cosshield` | `charged: u32` (official `CostumCharged`) |
| `Amulet` | `amulet` | `end_time`, `bound`, `upgrade: u8`, `strengthen: u8`, `upgrade_fail_count: u8`, `upgrade_option: 25 bytes`, `random_option_changed_count: u8`, options |
| `Weapon` | `weapon` | `upgrade: u8`, `strengthen: u8`, `upgrade_fail_count: u8`, `bound`, `mob_kills: 3 x {monster: u16, kills: u32}` [`{0xFFFF, 0}`], `title_mob_id: u16` [0xFFFF], `user_title: char[21]`, `gem_sockets: 3 x {gem_id: u16, rest_count: u8}` [`{0xFFFF, 0xFF}`], `max_socket_count: u8`, `created_socket_count: u8`, `end_time`, `random_option_changed_count: u8`, options |
| `Armor` | `armor shield boot` | `upgrade: u8`, `strengthen: u8`, `upgrade_fail_count: u8`, `bound`, `end_time`, `random_option_changed_count: u8`, options |
| `Armor` | `bracelet` | `end_time`, `bound`, `upgrade: u8`, `strengthen: u8`, `upgrade_fail_count: u8`, `random_option_changed_count: u8`, options |
| `Furniture` | `furniture` | `flag: u8`, `furniture_id: u16`, `end_time`, `loc_x`, `loc_y`, `loc_z`, `direct` (u32, the raw bits of a float), `endure_end_time: u32`, `endure_grade: u8`, `reward_money: u64` |
| `Decoration` | `decoration` | `end_time`, `bound` |
| `BindItem` | `binditem` | count u8, then up to 10 `portals` `{map_id: u16, x: u32, y: u32}` |
| `ItemChest` | `itemchest` | one byte: low nibble the count, high nibble `flag`; then up to 8 `contents` (u64) |
| `Riding` | `riding` | `hungry_point: u16`, `end_time`, u16 with `ride_num` (bits 0 to 14) and `during_riding` (bit 15), `bound`, `hp: u32`, `grade: u8`, `rare_fail_count: u16` |
| `Capsule` | `capsule` | `content: u64`, `usable_time: u32` |
| `ClosedCard` | `closedcard` | `serial_number: u32`, `card_id: u16`, `star: u8`, `group: u16` |
| `OpenCard` | `opencard` | `serial_number: u32`, `star: u8` |
| `Pet` | `pup` | `pet_reg_num: u32`, `pet_id: u32`, `name: char[17]`, `summoning: u8` |
| `None` | `skillscroll wtlicence gbcoin` (1 byte), `kq money` (none) | no fields |

- **End time** (`ShineDateTime`, u32): bits 0 to 7 the year minus 2000, 8 to 12 the month, 13 to 18 the day, 19 to 24 the hour, 25 to 31 the minute. `0` is `:not_started`, `0x76BBECFF` is `:never`, anything else a `NaiveDateTime` in server-local wall-clock time; `expires_at` in the database is UTC and the wire shows `Clock.local_time/1` of it.
- **`bound`** is a u32 0 or 1 (official `IsPutOnBelonged`).
- **Options** (official `ItemOptionStorage`): one byte `count <<< 1 ||| option_flag`, then per option `{type: u8, value: u16}`, at most 8.
- **D07-B14**: the original never writes the 1-byte attribute of `skillscroll`, `wtlicence` and `gbcoin`; we write 0 and ignore it on decode.
- **Stale bytes**: the original leaves stale bytes behind the NUL of the weapon's `user_title`; we write zeros (`Replay.Items.without_stale/2` zeroes them in the captured bytes before a comparison). The replay harness masks them in `0x3001`, `0x3002` and `0x305C` (`Replay.Items.title_stale/2`, `docs/technical/testing.md`, "Item masks").
- **Lot width**: the lot of a `Lot` is as wide as its class's field: 255 for the u8 classes, 65,535 for u16, 4,294,967,295 for u32 (`max_wire_lot/1`). `MaxLot` of `ItemInfo` is the game's limit for one item and lies below this width. `encode/1` and `item/2` return `{:ok, bytes}`; a value of a single-number field (`lot`, `upgrade`, `amount`, …, the `uint` fields of the layout) too big for its field is `{:error, :out_of_range}` and is never cut to fit. The option and portal tuples, the chest flag, `ride_num` and the year of an end time are not checked.

The stored form (`to_stored/1`) is `lot` (the lot of a `Lot`, at least 1; 1 for every other struct), `upgrade` (0 without the field), `end_time` (a date-time end time, else nil) and `attributes`: one entry per other field that differs from the class's default, keyed by the field name, with JSON values (integers, booleans, lower-case hex for `user_title`, `name` and `upgrade_option`, a list of lists for a list of tuples), plus `"end_time": "never"` for `:never`. `from_stored/2` starts from the default, sets the columns where the struct has the field and applies every attribute; an unknown key or a value of the wrong shape is `:error`. `test/proto/item_attr_test.exs` decodes and encodes all 793 item records of the Transcripts byte-exactly and checks their sizes against `Replay.Items.attr_size/2`.

## Results of `Proto.decode/1`

`{:ok, struct}`, `{:error, :unknown_opcode}`, or `{:error, :bad_size}` (payload of the wrong size, or fewer than 2 bytes).

## Known but unbuilt opcodes

`Proto.Opcodes` lists the client opcodes of the protocol per part: the 245 that the original Zone registers a handler for and the 167 of the original WorldManager. `Net.Connection` drops a client packet whose opcode is in the list of its part but has no packet module (`:unknown_opcode`), with one `debug` line, and closes on any other unknown opcode; Login has no list. The lists are literal (the Docker build does not copy `test/`) and were generated from the repository root with

```bash
jq -c '[.[] | select(any(.received_by[]?; startswith("zone:ShineObjectClass::ShinePlayer:"))) | .dept*1024+.cmd] | sort' test/fixtures/opcodes.json
jq -c '[.[] | select(any(.received_by[]?; startswith("wm:CParserClient:"))) | .dept*1024+.cmd] | sort' test/fixtures/opcodes.json
```

`test/proto/opcodes_test.exs` checks them against the file.
