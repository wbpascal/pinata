defmodule Zone.MapInstance do
  @moduledoc """
  One process per map instance (ADR 0009), registered in `Zone.MapRegistry` under `{world number, map name}`. Every
  call of the API waits 5 s at most for the answer (the application environment key `:map_call_ms`, which only tests
  set); the caller then exits with a timeout (`Zone.Presence` tells it apart from a dead map instance).

  The state holds the sight radius (`MapInfo.Sight`; 0 for a map without a row), the NPCs placed from `ShineNPC`
  (`Zone.Npc`, in file order, with their handles) and the shown ones by handle, the grid of every object position
  (`Zone.Grid`, cell size = the sight radius, 1600 when it is 0), the block data (`nil` until the first entry), the
  regen point of `MapInfo` (`:none` without a row), the players by object handle (`Zone.Player`), the ground items by
  object handle (`ground_items`, `Zone.GroundItem`), the chat rules of the map (`Zone.Chat.rules/1`), the tick count
  and the tick schedule. A player
  gets the next free handle from 8000 to 9499, counting on from the last one given and wrapping to 8000, so a freed
  handle is not reused before the wrap; 1500 players fill the map. A player enters in mode 0 (receives nothing,
  shown to nobody) and is in mode 1 after `login_complete/2`. The instance monitors the connection of each player
  and removes its players when it ends. It never touches the database: the connection saves its player through `Zone.Presence` (flow:
  `docs/technical/flows/leave-world.md`). Stopped in order (`:normal`, `:shutdown`), it sends each player's
  connection `{:cluster, {:map_stopped, player}}` so the connection saves that snapshot and closes; a crash sends
  nothing. The map ticks every 100 ms through `Clock.send_after/3`, only while it has
  players. Each tick is the telemetry span `[:pinata, :tick]` (`docs/technical/telemetry.md`).

  Sight (`Zone.Sight`, `docs/technical/sight.md`): `login_complete/2` runs the entry exchange, `step/3` sends the
  appears and disappears of a position change, `inform/3` answers `0x1C01`, a player that leaves is announced with
  `0x1805` to the players in sight. Packets for other players go to their connections as
  `{:cluster, {:packets, packets}}`.

  Movement (`docs/technical/movement.md`, flow: `docs/technical/flows/movement.md`): `move/5` checks a walk or run
  request (`0x2017` / `0x2019`) against the server position and the block data, starts the player's mover
  (`Zone.Mover`) and relays `0x2018` / `0x201A` to the players in sight; a refusal sends `0x201B` to the player.
  `stop/3` (`0x2012`) ends the mover and relays `0x2013`, or refuses with `0x201B`. Both first step the mover to the
  millisecond of the clock. Each tick steps every mover in ascending handle order, in slices of at most 100 ms: each
  slice runs the block check and the sight rule (`step/3`); a mover stuck in blocked cells is pulled back to its last
  good position (`0x2013` to the players in sight, `0x204A` to the player). Packets for the requesting player go to
  its connection like all others, so their order holds.

  Delivery: each operation that answers its caller with packets names its mode in its spec. Reply mode (`t:in_reply/0`:
  `login_complete/2`, `inform/3`, `chat/4`, `drop/4`, `pick_up/4`, `heal/4`): the caller's packets come in the reply,
  and the connection sends them when it handles the reply, ahead of packets pushed earlier that still wait in its
  mailbox.
  Mailbox mode (`t:in_mailbox/0`: `move/5`, `stop/3`, `action/3`): the caller's packets are pushed to its connection
  before the reply, behind every packet pushed earlier, so their order with the packets of ticks holds. Both modes
  stay: merging them would change which packets can overtake which. Every other operation sends its caller no answer
  packet; a mover step run by `player/2`, `npc/3` or `near_npc?/3` pushes its sight packets like a tick. A
  connection calls the map instance only through `Zone.Presence`.

  Chat (`Zone.Chat`, `docs/technical/flows/chat.md`): `chat/4` checks a line of a player in mode 1 against the map's
  rules and the player's `chat` state, sends a passed line to the other receivers (the players in sight for normal
  chat, every player in mode 1 for a shout) and returns the speaker's own packets: its copy of the line, `0x0848`
  for a spam block, or nothing.

  Map change (flow: `docs/technical/flows/map-change.md`): `npc/3` answers a click on an NPC within 1000 units of the
  player (mode 1, mover stepped to now) with the NPC and the player's position; `near_npc?/3` tells whether the player
  stands within 1000 units of a shown NPC of a mob name (the town portal check); `relocate/3` moves a player inside
  the map instance for `0x1809`: `0x1805` to the players in sight, the new position, mode 0, mover and chat state
  reset, the handle kept. `enter/3` takes a player from another map instance of this node under the handle it has
  (a `0x1809` between two instances), or refuses with `:handle_taken`; a connection whose `enter/3` got no answer in
  time sends `discard/3`, which is behind the enter in the mailbox and takes a late player out again. Every arrival
  (`enter/2`, `enter/3`, `relocate/3`) is placed by `Zone.Placement` on the nearest free cell of the wanted point, else of the regen point
  (an `info` line), else refused with `:no_free_cell`; the placed point is stored, put in the grid and returned.

  Actions (`docs/technical/flows/actions.md`): `action/3` relays an emote (`0x2021`) or an emote stop (`0x2023`) to
  the players in sight and the player itself, a jump (`0x2025`) or a stance change (`0x2009`) to the players in sight
  only, and keeps the emote state of `Zone.Player` that later appears show. `login_complete/2`, an accepted move, a
  jump and a stance change clear the emote state; a stop, a refusal and a pull-back do not.

  GM commands (flow: `docs/technical/flows/gm-commands.md`): `action/3` also runs `:hide` (`0x1805` to the players
  that saw the GM, `0x242A` to the GM, sub-layer 3), `:show` (sub-layer 0, `0x2428` to the GM and the players that
  see it now; nothing when the GM is not hidden) and `{:dimension, n}` (the exchange of `Zone.Sight.dimension/3`:
  `0x1805` to the players in sight under the old number, to the GM the `0x1C0E` of what it no longer sees and the
  appears of what it sees only now, the GM's appear to the players that see it under the new number). After `:show`
  nothing announces the GM. `relocate/3` and every entry reset both.
  Soul stones (`docs/technical/flows/soul-stones.md`): `action/3` with `{:soul_stone, kind, heal}` heals the player
  up to its maxima (`Zone.Player`: `max_hp`, `max_sp`) and stores the new HP or SP and, for HP, the next change
  counter `hp_order`; the players in sight get `0x500B` / `0x500C` with the user's handle, the user only `0x240E` /
  `0x240F`, in mailbox mode. The emote state is not touched. The connection has spent the stone before the action
  (`Zone.SoulStone`). `{:set_hp, n}` and `{:set_sp, n}` (`&sethp`,
  `&setsp`) set the current HP / SP of the GM between 1 and its maximum (`Zone.Player.max_hp` / `max_sp`) and send
  `0x240E` / `0x240F` to the GM only.
  `free_spot/1` draws a free point of the map for `&linkto` without argument.

  Ground items (`Zone.GroundItem`, flow: `docs/technical/flows/ground-items.md`): `drop/4` puts an item instance of a
  player in mode 1 (mover stepped to now) on the ground. The item gets the next free handle from 10500 to 13499,
  counting on from the last one given and wrapping to 10500 (`{:error, :pool_full}` when all 3000 are in use), and a
  spot of `Zone.Placement` around the player's position with spacing 25, refusing a point within 25 units of another
  ground item of any dimension (`{:error, :no_spot}`). Its `0x1C0A` goes to every viewer (`Zone.Sight.viewers/2`)
  with the bit of each; the dropper's own comes in the reply. Each tick, after the movers and with the same time,
  walks the ground items in ascending handle order: when the pick-up right ends (`right_until`) the right becomes
  `:all` and `0x1C0A` goes out again to every viewer; at `vanish_at` `0x1805` goes to every viewer and the item is
  removed. An overdue item is handled on the first tick after a player enters (the map ticks only with players).
  `ground_item/3` reads the ground item that a player may pick up (the checks in order: no player in mode 1, no
  such object, a player or NPC handle or another dimension, farther than 125 units, no pick-up right); `pick_up/4`
  runs the same checks and removes the item when its instance key is the given one. The other viewers get `0x3014`
  then `0x1805`; the picker's own `0x1805` comes in the reply.
  Ground items stay when their dropper leaves and die with the map instance; the dropped inventory item is
  game-logged, but the ground-item state itself is not persisted.

  Equipment (flow: `docs/technical/flows/equipment.md`): `equipment/4` sets the equipment look of a player after an
  equip or unequip and pushes one brief per changed slot to the players in sight that are shown it; the player
  itself gets none (its connection sent its own packets). A player that enters sight later gets the look in its
  appear packet.

  Items (flow: `docs/technical/flows/item-use.md`): `heal/4` raises the HP and SP of a player after an item use, up
  to `max_hp` / `max_sp` of `Zone.Player`, and returns its `0x240E` / `0x240F`. The map instance holds no item
  instance; the connection does (`Zone.Items`).
  """

  use GenServer

  alias GameData.BlockData
  alias Proto.Packets.ActMovefailAck
  alias Proto.Packets.ActReinforceStopCmd
  alias Proto.Packets.ActSomeeonejumpCmd
  alias Proto.Packets.ActSomeonechangemodeCmd
  alias Proto.Packets.ActSomeoneemoticonCmd
  alias Proto.Packets.ActSomeoneemoticonstopCmd
  alias Proto.Packets.ActSomeonemoverunCmd
  alias Proto.Packets.ActSomeonemovewalkCmd
  alias Proto.Packets.ActSomeonestopCmd
  alias Proto.Packets.BatAbstateinformNoeffectCmd
  alias Proto.Packets.BatAbstateresetCmd
  alias Proto.Packets.BatHpchangeCmd
  alias Proto.Packets.BatSpchangeCmd
  alias Proto.Packets.ItemSomeonepickCmd
  alias Proto.Packets.MapLogoutCmd
  alias Proto.Packets.MiscChatBlockSpamerBlocktimeCmd
  alias Proto.Packets.SoulstoneHpSomeoneuseCmd
  alias Proto.Packets.SoulstoneSpSomeoneuseCmd
  alias Zone.GroundItem
  alias Zone.Mover

  require Logger

  @tick_ms 100
  # NPC handles 17084 to 17339, docs/knowledge/Z01.md §3
  @first_npc_handle 17_084
  # player handles, docs/knowledge/Z01.md §3
  @first_handle 8000
  @last_handle 9499
  # ground item handles, the original's pool of 3000 per zone (Z05 §3)
  @first_ground_handle 10_500
  @last_ground_handle 13_499
  # a ground item is picked up within 125 units: dist² above 0x3D08 refuses (Z04 §3.3)
  @pick_reach2 15_625
  # two ground items keep 25 units apart: so_collesioncheck refuses dist² < 25²
  @ground_spacing 25
  # a claimed position (from, loc) must lie within 200 units of the server position: dist² < 40 001 (Z02 §2)
  @reach2 40_001
  # the block check probes around a blocked step only when the last good position is farther than 30 units
  @stuck2 899
  # an NPC acts on a click within 1000 units: dist² ≤ 1 000 000 (Z02 §6.2)
  @npc_reach2 1_000_000
  # ShineObject::so_defstopmotion: what ClearEmoticon writes (Z02 §2 says {0, 0}; the binary and capture 45 win)
  @no_emote {0xFF, 0xFFFF}

  @type action ::
          {:emote, 0..255}
          | {:emote_stop, 0..255, 0..0xFFFF}
          | :jump
          | {:stance, 1 | 2}
          | :hide
          | :show
          | {:dimension, integer()}
          | {:soul_stone, :hp | :sp, heal :: non_neg_integer()}
          | {:set_hp, integer()}
          | {:set_sp, integer()}

  @typedoc """
  Reply mode: the list is every packet for the caller's own connection. The connection sends it when it handles the
  reply, so these packets overtake packets that still wait in its mailbox.
  """
  @type in_reply :: [struct()]

  @typedoc """
  Mailbox mode: the reply carries no packet. The caller's packets were sent to its connection as
  `{:cluster, {:packets, packets}}` before the reply, behind every packet pushed earlier, so their order with the
  packets of ticks holds. `Zone.Presence` takes them from the mailbox right after the call.
  """
  @type in_mailbox :: :ok

  # STA_GMHIDEMODE and the keep time of &hide (capture 14, 392.45 s)
  @gm_hide 288
  @gm_hide_ms 4_200_000_000

  @spec start_link({Cluster.Registry.world_id(), binary(), Path.t()}) :: GenServer.on_start()
  def start_link({world_id, map_name, _data_dir} = arg),
    do: GenServer.start_link(__MODULE__, arg, name: {:via, Registry, {Zone.MapRegistry, {world_id, map_name}}})

  @spec whereis(Cluster.Registry.world_id(), binary()) :: {:ok, pid()} | :error
  def whereis(world_id, map_name) do
    case Registry.lookup(Zone.MapRegistry, {world_id, map_name}) do
      [{pid, _value}] -> {:ok, pid}
      [] -> :error
    end
  end

  @doc """
  A player enters in mode 0 and gets its object handle. The first entry reads the block data; when that fails the
  entry is refused. A full map (1500 players) refuses too. The player is placed on the nearest free cell of its point
  (`Zone.Placement`), or of the map's regen point when there is none in reach; `{:error, :no_free_cell}` when both
  fail. Returns the stored player (handle, placed `x`, `y` and `last_good`).
  """
  @spec enter(pid(), Zone.Player.t()) ::
          {:ok, Zone.Player.t()} | {:error, :no_block_data | :full | :no_free_cell}
  def enter(pid, %Zone.Player{} = player), do: call(pid, {:enter, player})

  @doc """
  As `enter/2`, but under a handle the player already has (a `0x1809` from another map instance of this node);
  `{:error, :handle_taken}` when the handle is in use here.
  """
  @spec enter(pid(), Zone.Player.t(), 8000..9499) ::
          {:ok, Zone.Player.t()} | {:error, :no_block_data | :full | :handle_taken | :no_free_cell}
  def enter(pid, %Zone.Player{} = player, handle) when handle in @first_handle..@last_handle,
    do: call(pid, {:enter, player, handle})

  @doc "The player of the handle has loaded the map (`0x1803`): mode 1, and the answer packets of `Zone.MapEntry`."
  @spec login_complete(pid(), 8000..9499) :: {:ok, in_reply()} | {:error, :not_entered}
  def login_complete(pid, handle), do: call(pid, {:login_complete, handle})

  @doc "Removes the player of the handle and returns it as it was on the map; `:error` for an unknown handle."
  @spec leave(pid(), 8000..9499) :: {:ok, Zone.Player.t()} | :error
  def leave(pid, handle), do: call(pid, {:leave, handle})

  @doc """
  Removes the player under the handle if it belongs to the connection `conn`; does not wait. A connection whose
  `enter/3` got no answer in time sends it: it is behind the enter in the mailbox, so a late entry is taken out
  again (flow: `docs/technical/flows/map-change.md`).
  """
  @spec discard(pid(), 8000..9499, pid()) :: :ok
  def discard(pid, handle, conn) when is_pid(conn), do: GenServer.cast(pid, {:discard, handle, conn})

  @doc "The current player of the handle, its mover stepped to now (mode 1)."
  @spec player(pid(), 8000..9499) :: {:ok, Zone.Player.t()} | :error
  def player(pid, handle), do: call(pid, {:player, handle})

  @doc """
  The player of the handle stands at a new point: the appear and disappear packets go to the players concerned.
  The caller has checked the point; the same function is the one way the mover sets a position.
  """
  @spec step(pid(), 8000..9499, Zone.Grid.point()) :: :ok | {:error, :not_entered}
  def step(pid, handle, {x, y}) when is_integer(x) and x >= 0 and is_integer(y) and y >= 0,
    do: call(pid, {:step, handle, {x, y}})

  @doc """
  A walk (`0x2017`) or run (`0x2019`) request from `from` to `to`. Refused with `0x201B {server position}` when
  `from == to`, when `from` is 200 units or more from the server position, when the target or the current position
  has no free cell around it, or when the line to the target is blocked. Otherwise the mover starts and the move
  packet goes to the players in sight with the server position as `from`. A player in mode 0 is ignored.
  """
  @spec move(pid(), 8000..9499, :walk | :run, Zone.Grid.point(), Zone.Grid.point()) ::
          in_mailbox() | {:error, :not_entered}
  def move(pid, handle, kind, {fx, fy} = from, {tx, ty} = to)
      when kind in [:walk, :run] and is_integer(fx) and fx >= 0 and is_integer(fy) and fy >= 0 and is_integer(tx) and
             tx >= 0 and is_integer(ty) and ty >= 0,
      do: call(pid, {:move, handle, kind, from, to})

  @doc """
  A stop request (`0x2012`) at `loc`: when `loc` lies within 200 units and has a free cell, the mover ends and
  `0x2013 {server position}` goes to the players in sight; else `0x201B`. `loc` is never stored.
  """
  @spec stop(pid(), 8000..9499, Zone.Grid.point()) :: in_mailbox() | {:error, :not_entered}
  def stop(pid, handle, {x, y} = loc) when is_integer(x) and x >= 0 and is_integer(y) and y >= 0,
    do: call(pid, {:stop, handle, loc})

  @doc """
  An action of the player of the handle, already checked by the caller. `{:emote, id}` sends `0x2021` to the player
  and the players in sight and sets the emote state to `{id, 0}`; `{:emote_stop, id, frame}` sends `0x2023` the same
  way and sets `{id, frame}`; `:jump` sends `0x2025` and `{:stance, s}` sends `0x2009` to the players in sight only,
  both clear the emote state (`{0xFF, 0xFFFF}`), the stance change also sets the stance. The GM commands: `:hide`
  sends `0x1805` to the players in sight, sets sub-layer 3 and sends `0x242A {288, 4200000000}` to the GM; `:show`
  of a hidden GM sets sub-layer 0 and sends `0x2428 {handle, 288}` to the GM and the players that see it now, of a
  GM that is not hidden nothing; `{:dimension, n}` sets the new number (also when it is the same) and sends the
  exchange of `Zone.Sight.dimension/3`: `0x1805` to the players in sight under the old number, to the GM the
  `0x1C0E` of the objects it no longer sees and the appears of those it sees only now, the GM's appear to the
  players that see it under the new number. `{:soul_stone, kind, heal}` (a soul stone the connection has already
  spent) heals HP or SP by `heal` up to `max_hp` / `max_sp` of the player and sends `0x500B` / `0x500C {handle}` to
  the players in sight and `0x240E {hp, order}` (the next `hp_order`) / `0x240F {sp}` to the player. The mover is
  stepped to the millisecond first and keeps running. `{:set_hp, n}` sets `character.hp` to `max(1, min(n, max_hp))`, counts
  `hp_order` up by one (16 bits) and sends `0x240E {hp, order}` to the GM only; `{:set_sp, n}` sets `character.sp`
  to `max(1, min(n, max_sp))` and sends `0x240F {sp}` to the GM only. The mover is stepped to the millisecond first
  and keeps running. A player in mode 0 is ignored.
  """
  @spec action(pid(), 8000..9499, action()) :: in_mailbox() | {:error, :not_entered}
  def action(pid, handle, {:emote, id} = action) when id in 0..255, do: call(pid, {:action, handle, action})

  def action(pid, handle, {:emote_stop, id, frame} = action) when id in 0..255 and frame in 0..0xFFFF,
    do: call(pid, {:action, handle, action})

  def action(pid, handle, :jump), do: call(pid, {:action, handle, :jump})

  def action(pid, handle, {:stance, s} = action) when s in [1, 2], do: call(pid, {:action, handle, action})

  def action(pid, handle, action) when action in [:hide, :show], do: call(pid, {:action, handle, action})

  def action(pid, handle, {:dimension, n} = action) when is_integer(n),
    do: call(pid, {:action, handle, action})

  def action(pid, handle, {:soul_stone, kind, heal} = action)
      when kind in [:hp, :sp] and is_integer(heal) and heal >= 0,
      do: call(pid, {:action, handle, action})

  def action(pid, handle, {kind, n} = action) when kind in [:set_hp, :set_sp] and is_integer(n),
    do: call(pid, {:action, handle, action})

  @doc """
  A random point of the map whose cell is free (`&linkto` without argument); `:error` without block data (no player
  entered yet) or when 100 draws found none.
  """
  @spec free_spot(pid()) :: {:ok, Zone.Grid.point()} | :error
  def free_spot(pid), do: call(pid, :free_spot)

  @doc "Sets the dimension and the sub-layer of the player of the handle; sends nothing."
  @spec set_layer(pid(), 8000..9499, integer(), 0..5) :: :ok | {:error, :not_entered}
  def set_layer(pid, handle, dimension, sub_layer) when is_integer(dimension) and sub_layer in 0..5,
    do: call(pid, {:set_layer, handle, dimension, sub_layer})

  @doc "The answer to `0x1C01` of the player of `requester` for an object handle; `[]` when it is not on the map."
  @spec inform(pid(), 8000..9499, non_neg_integer()) :: in_reply()
  def inform(pid, requester, handle), do: call(pid, {:inform, requester, handle})

  @doc """
  A chat line of the player of the handle (`Zone.Chat`): returns the packets for the speaker's own connection (its
  copy of the line, or `0x0848`, or nothing) and sends the line to the other receivers: the players in sight for
  `:normal`, every player in mode 1 for `:shout`. `[]` for an unknown handle or a player in mode 0.
  """
  @spec chat(pid(), 8000..9499, :normal | :shout, Zone.Chat.line()) :: in_reply()
  def chat(pid, handle, kind, line) when kind in [:normal, :shout],
    do: call(pid, {:chat, handle, kind, line})

  @doc """
  The NPC the player of the handle clicked (`0x200A`) and the player's position: the player is in mode 1 (its mover
  stepped to now) and stands within 1000 units of a shown NPC with this handle; else `:error`.
  """
  @spec npc(pid(), 8000..9499, non_neg_integer()) :: {:ok, Zone.Npc.t(), Zone.Grid.point()} | :error
  def npc(pid, handle, npc_handle), do: call(pid, {:npc, handle, npc_handle})

  @doc "Whether the player of the handle (mode 1, mover stepped to now) stands within 1000 units of a shown NPC of the mob name."
  @spec near_npc?(pid(), 8000..9499, binary()) :: boolean()
  def near_npc?(pid, handle, mob_name), do: call(pid, {:near_npc?, handle, mob_name})

  @doc """
  Moves the player of the handle to a point of the same map instance (`0x1809`): `0x1805` to the players in sight
  (mode 1 only), then the new position, mode 0, no mover, no move, the chat state of a fresh entry, dimension 0 and
  sub-layer 0 (a hidden GM is visible again; no `0x2428` is sent); the handle stays. The new position is placed as in
  `enter/2`. Returns the stored player; `{:error, :not_on_map}` for an unknown handle, `{:error, :no_free_cell}`
  when no point can be placed (nothing sent, nothing changed).
  """
  @spec relocate(pid(), 8000..9499, Zone.Grid.point()) ::
          {:ok, Zone.Player.t()} | {:error, :not_on_map | :no_free_cell}
  def relocate(pid, handle, {x, y} = point) when is_integer(x) and x >= 0 and is_integer(y) and y >= 0,
    do: call(pid, {:relocate, handle, point})

  @typedoc "The refusals of `ground_item/3` and `pick_up/4`, in the order of the checks."
  @type pick_refusal :: :not_entered | :unknown | :not_pickable | :too_far | :no_right

  @doc """
  Reads the ground item that the player of the handle (mode 1, mover stepped to now) may pick up and returns it with
  the stepped player. The checks in order: no player in mode 1 `:not_entered`; no object with `item_handle`
  `:unknown`; a player or NPC handle, or a ground item the player is not shown (`Zone.Sight.sees?/2`)
  `:not_pickable`; farther than 125 units `:too_far`; no pick-up right `:no_right`. Nothing changes.
  """
  @spec ground_item(pid(), 8000..9499, non_neg_integer()) ::
          {:ok, GroundItem.t(), Zone.Player.t()} | {:error, pick_refusal()}
  def ground_item(pid, handle, item_handle) when is_integer(item_handle),
    do: call(pid, {:ground_item, handle, item_handle})

  @doc """
  Takes the ground item of `item_handle` for the player of the handle: the checks of `ground_item/3`, then the item
  is removed when its instance key is `key` (another key: `:unknown`). Every other viewer gets `0x3014` then
  `0x1805`; the reply carries the picker's own `0x1805` (empty when the picker does not see the item). A refusal
  changes nothing.
  """
  @spec pick_up(pid(), 8000..9499, non_neg_integer(), pos_integer()) :: {:ok, in_reply()} | {:error, pick_refusal()}
  def pick_up(pid, handle, item_handle, key) when is_integer(item_handle) and is_integer(key),
    do: call(pid, {:pick_up, handle, item_handle, key})

  @doc """
  Puts an item instance of the player of the handle (mode 1, mover stepped to now) on the ground as a ground item
  (`Zone.GroundItem`): the next free ground item handle, a spot around the player, the pick-up right of the dropper
  for `looting` ms and the vanish after `vanish` ms. The `0x1C0A` goes to every other viewer; the reply carries the
  dropper's own (empty when the dropper does not see it). A refusal changes nothing: `:not_entered` (no player in
  mode 1), `:pool_full` (3000 ground items), `:no_spot`.
  """
  @spec drop(pid(), 8000..9499, Zone.Items.Instance.t(), GroundItem.times()) ::
          {:ok, in_reply()} | {:error, :not_entered | :pool_full | :no_spot}
  def drop(pid, handle, %Zone.Items.Instance{} = instance, %{looting: looting, vanish: vanish} = times)
      when is_integer(looting) and looting >= 0 and is_integer(vanish) and vanish >= 0,
      do: call(pid, {:drop, handle, instance, times})

  @doc """
  Heals the player of the handle (any mode) by `hp` and `sp` (an item use, `Zone.ItemUse`): each value rises by the
  gain up to `max_hp` / `max_sp` of `Zone.Player`; a value already at or above its maximum stays. Reply mode: the
  packets for the caller are `0x240E` (the new HP, `hp_order` one higher, wrapping at 16 bits) when the HP changed,
  then `0x240F` (the new SP) when the SP changed. Nothing goes to other players. `{:error, :not_entered}` for an
  unknown handle.
  """
  @spec heal(pid(), 8000..9499, non_neg_integer(), non_neg_integer()) :: {:ok, in_reply()} | {:error, :not_entered}
  def heal(pid, handle, hp, sp) when is_integer(hp) and hp >= 0 and is_integer(sp) and sp >= 0,
    do: call(pid, {:heal, handle, hp, sp})

  @doc """
  Sets the equipment look of the player of the handle (any mode) after an equip or unequip (`Zone.Equip`) and sends
  the briefs of the changed slots (`Zone.Equipment.change_briefs/2`) to the players in sight that are shown the
  player (mailbox: `{:cluster, {:packets, briefs}}`); the player itself gets none, and a player in mode 0 reaches
  nobody. An empty list of changes sets the look and sends nothing. `{:error, :not_entered}` for an unknown handle.
  """
  @spec equipment(pid(), 8000..9499, Persistence.Equipment.t(), [Zone.Equipment.change()]) ::
          :ok | {:error, :not_entered}
  def equipment(pid, handle, %Persistence.Equipment{} = look, changes) when is_list(changes),
    do: call(pid, {:equipment, handle, look, changes})

  # 5 s as GenServer.call/2; tests shorten it (as :auto_save_ms of Zone.Handler)
  defp call(pid, request), do: GenServer.call(pid, request, Application.get_env(:pinata, :map_call_ms, 5_000))

  @impl GenServer
  def init({world_id, name, data_dir}) do
    # terminate/2 runs on a supervisor shutdown only when exits are trapped.
    Process.flag(:trap_exit, true)

    {radius, regen} =
      case GameData.fetch(GameData.MapInfo, name) do
        {:ok, %{sight: sight, regen_x: rx, regen_y: ry}} ->
          {sight, {rx, ry}}

        :error ->
          Logger.info("Zone: map #{name}: no MapInfo row, sight radius 0")
          {0, :none}
      end

    npcs =
      GameData.ShineNpc
      |> GameData.lookup(:map, name)
      |> Enum.with_index(@first_npc_handle)
      |> Enum.map(fn {row, handle} -> Zone.Npc.new(row, handle) end)

    _ =
      for %Zone.Npc{brief: :none} = npc <- npcs,
          do: Logger.info("Zone: map #{name}: NPC #{npc.row.mob_name} not shown: no MobInfo row")

    shown = for %Zone.Npc{brief: %{}} = npc <- npcs, do: npc
    grid = Enum.reduce(shown, Zone.Grid.new(if(radius > 0, do: radius, else: 1600)), &put_grid(&2, &1))

    # A cast to a name nobody holds is dropped (an instance started alone).
    GenServer.cast(Zone.Maps, {:watch, world_id, name, self()})

    {:ok,
     %{
       world: world_id,
       name: name,
       data_dir: data_dir,
       radius: radius,
       npcs: npcs,
       npc_index: Map.new(shown, &{&1.handle, &1}),
       grid: grid,
       block_data: nil,
       regen: regen,
       chat: Zone.Chat.rules(name),
       players: %{},
       next_handle: @first_handle,
       ground_items: %{},
       next_ground_handle: @first_ground_handle,
       ticks: 0,
       tick_ref: nil,
       next_tick: 0
     }}
  end

  @impl GenServer
  def handle_call({:enter, player}, _from, state), do: enter_with(state, player, &next_free/1)

  def handle_call({:enter, player, handle}, _from, state) do
    enter_with(state, player, fn state ->
      if Map.has_key?(state.players, handle),
        do: {:error, :handle_taken},
        else: {:ok, handle, state.next_handle}
    end)
  end

  def handle_call({:login_complete, handle}, _from, state) do
    case state.players do
      %{^handle => %Zone.Player{mode: 0} = player} ->
        player = %{player | mode: 1}
        state = put_in(state.players[handle], player)
        {packets, deliveries} = Zone.Sight.entry(view(state), player)
        deliver(deliveries)
        # the original's 0x1803 handler clears the emote state after the exchange (capture 45 index 235 against 888)
        state = put_in(state.players[handle], %{player | emoticon: @no_emote})
        {:reply, {:ok, Zone.MapEntry.login_complete(player, packets)}, state}

      %{} ->
        {:reply, {:error, :not_entered}, state}
    end
  end

  def handle_call({:leave, handle}, _from, state) do
    case Map.fetch(state.players, handle) do
      {:ok, player} -> {:reply, {:ok, player}, remove(state, &(&1 == handle))}
      :error -> {:reply, :error, state}
    end
  end

  def handle_call({:player, handle}, _from, state) do
    case stepped(state, handle) do
      {:ok, state, player} -> {:reply, {:ok, player}, state}
      # mode 0 has no mover
      :error -> {:reply, Map.fetch(state.players, handle), state}
    end
  end

  def handle_call({:step, handle, point}, _from, state) do
    case state.players do
      %{^handle => %Zone.Player{} = player} ->
        {state, deliveries} = place(state, player, point)
        deliver(deliveries)
        {:reply, :ok, state}

      %{} ->
        {:reply, {:error, :not_entered}, state}
    end
  end

  def handle_call({:npc, handle, npc_handle}, _from, state) do
    case stepped(state, handle) do
      {:ok, state, %Zone.Player{x: x, y: y}} ->
        npc = Map.get(state.npc_index, npc_handle)
        reply = if match?(%Zone.Npc{}, npc) and near?(npc, {x, y}), do: {:ok, npc, {x, y}}, else: :error
        {:reply, reply, state}

      :error ->
        {:reply, :error, state}
    end
  end

  def handle_call({:near_npc?, handle, mob_name}, _from, state) do
    case stepped(state, handle) do
      {:ok, state, %Zone.Player{x: x, y: y}} ->
        near = Enum.any?(Map.values(state.npc_index), &(&1.row.mob_name == mob_name and near?(&1, {x, y})))
        {:reply, near, state}

      :error ->
        {:reply, false, state}
    end
  end

  def handle_call({:relocate, handle, point}, _from, state) do
    with %{^handle => %Zone.Player{} = player} <- state.players,
         {:ok, {x, y}} <- mark(state, point) do
      if player.mode == 1, do: broadcast(state, player, [%MapLogoutCmd{handle: handle}])

      moved = Zone.Player.reset(player, {x, y})

      grid = state.grid |> Zone.Grid.delete(handle, {player.x, player.y}) |> put_grid(moved)
      {:reply, {:ok, moved}, %{state | players: Map.put(state.players, handle, moved), grid: grid}}
    else
      {:error, :no_free_cell} = refused -> {:reply, refused, state}
      %{} -> {:reply, {:error, :not_on_map}, state}
    end
  end

  def handle_call({:move, handle, kind, from, to}, _from, state),
    do: movement(state, handle, fn state, player, now -> check_move(state, player, kind, from, to, now) end)

  def handle_call({:stop, handle, loc}, _from, state),
    do: movement(state, handle, fn state, player, _now -> check_stop(state, player, loc) end)

  def handle_call({:action, handle, action}, _from, state),
    do: movement(state, handle, fn state, player, _now -> act(state, player, action) end)

  def handle_call({:drop, handle, instance, times}, _from, state) do
    with {:ok, state, player} <- stepped(state, handle),
         {:ok, item_handle} <- free_ground_handle(state),
         {:ok, point} <- ground_spot(state, player) do
      item = GroundItem.new(item_handle, point, player, instance, times, Clock.monotonic_time(:millisecond))

      state = %{
        state
        | ground_items: Map.put(state.ground_items, item_handle, item),
          grid: put_grid(state.grid, item),
          next_ground_handle: if(item_handle == @last_ground_handle, do: @first_ground_handle, else: item_handle + 1)
      }

      viewers = Zone.Sight.viewers(view(state), item)
      deliver(for v <- viewers, v.handle != handle, do: {v, [GroundItem.brief(item, v)]})
      own = if Enum.any?(viewers, &(&1.handle == handle)), do: [GroundItem.brief(item, player)], else: []
      {:reply, {:ok, own}, state}
    else
      :error -> {:reply, {:error, :not_entered}, state}
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:ground_item, handle, item_handle}, _from, state) do
    case pickable(state, handle, item_handle) do
      {:ok, state, player, item} -> {:reply, {:ok, item, player}, state}
      {:error, state, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:pick_up, handle, item_handle, key}, _from, state) do
    case pickable(state, handle, item_handle) do
      {:ok, state, player, %GroundItem{instance: %{key: ^key}} = item} ->
        viewers = Zone.Sight.viewers(view(state), item)
        state = remove_ground_item(state, item)
        gone = %MapLogoutCmd{handle: item.handle}

        picked = %ItemSomeonepickCmd{
          picker: player.character.name,
          item_id: item.instance.item_id,
          lot: item.instance.lot
        }

        deliver(for v <- viewers, v.handle != handle, do: {v, [picked, gone]})
        own = if Enum.any?(viewers, &(&1.handle == handle)), do: [gone], else: []
        {:reply, {:ok, own}, state}

      {:ok, state, _player, %GroundItem{}} ->
        {:reply, {:error, :unknown}, state}

      {:error, state, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:free_spot, _from, state), do: {:reply, free_spot(state.block_data, 100), state}

  def handle_call({:set_layer, handle, dimension, sub_layer}, _from, state) do
    case state.players do
      %{^handle => %Zone.Player{} = player} ->
        player = %{player | dimension: dimension, sub_layer: sub_layer}
        {:reply, :ok, put_in(state.players[handle], player)}

      %{} ->
        {:reply, {:error, :not_entered}, state}
    end
  end

  def handle_call({:heal, handle, hp, sp}, _from, state) do
    case state.players do
      %{^handle => %Zone.Player{character: c} = player} ->
        new_hp = raise_to(c.hp, hp, player.max_hp)
        new_sp = raise_to(c.sp, sp, player.max_sp)
        order = if new_hp != c.hp, do: rem(player.hp_order + 1, 0x10000), else: player.hp_order
        player = %{player | character: %{c | hp: new_hp, sp: new_sp}, hp_order: order}

        packets =
          if(new_hp != c.hp, do: [%BatHpchangeCmd{hp: new_hp, order: order}], else: []) ++
            if new_sp != c.sp, do: [%BatSpchangeCmd{sp: new_sp}], else: []

        {:reply, {:ok, packets}, put_in(state.players[handle], player)}

      %{} ->
        {:reply, {:error, :not_entered}, state}
    end
  end

  def handle_call({:equipment, handle, look, changes}, _from, state) do
    case state.players do
      %{^handle => %Zone.Player{} = player} ->
        player = %{player | equipment: look}
        state = put_in(state.players[handle], player)

        case Zone.Equipment.change_briefs(handle, changes) do
          [] -> :ok
          briefs -> broadcast(state, player, briefs)
        end

        {:reply, :ok, state}

      %{} ->
        {:reply, {:error, :not_entered}, state}
    end
  end

  def handle_call({:inform, requester, handle}, _from, state) do
    case state.players do
      %{^requester => %Zone.Player{} = player} -> {:reply, Zone.Sight.inform(view(state), player, handle), state}
      %{} -> {:reply, [], state}
    end
  end

  def handle_call({:chat, handle, kind, line}, _from, state) do
    case state.players do
      %{^handle => %Zone.Player{mode: 1} = player} ->
        now = Clock.monotonic_time(:millisecond)
        {verdict, chat} = Zone.Chat.check(kind, player.chat, player.character.level, state.chat, now)
        player = %{player | chat: chat}
        state = put_in(state.players[handle], player)

        case verdict do
          :pass ->
            packet = Zone.Chat.packet(kind, player, line)
            kind |> others(state, player) |> Enum.map(&{&1, [packet]}) |> deliver()
            {:reply, [packet], state}

          :silent ->
            {:reply, [], state}

          {:blocked, seconds} ->
            {:reply, [%MiscChatBlockSpamerBlocktimeCmd{block_time: seconds}], state}
        end

      %{} ->
        {:reply, [], state}
    end
  end

  @impl GenServer
  def handle_cast({:discard, handle, conn}, state) do
    case state.players do
      %{^handle => %Zone.Player{conn: ^conn}} -> {:noreply, remove(state, &(&1 == handle))}
      %{} -> {:noreply, state}
    end
  end

  # The ref ends a tick chain: a leave and a new entry inside 100 ms would otherwise run two chains.
  @impl GenServer
  def handle_info({:tick, ref}, %{tick_ref: ref} = state) do
    metadata = %{world: state.world, map: state.name}

    :telemetry.span([:pinata, :tick], metadata, fn ->
      now = Clock.monotonic_time(:millisecond)
      next = state.next_tick + @tick_ms
      Clock.send_after(self(), {:tick, ref}, max(next - now, 0))

      {state, deliveries} =
        for {handle, %Zone.Player{mover: %Mover{}}} <- Enum.sort(state.players), reduce: {state, []} do
          {state, acc} ->
            {state, deliveries} = advance(state, handle, now)
            {state, acc ++ deliveries}
        end

      {state, item_deliveries} = ground_tick(state, now)
      deliver(deliveries ++ item_deliveries)
      {{:noreply, %{state | ticks: state.ticks + 1, next_tick: next}}, metadata}
    end)
  end

  def handle_info({:tick, _stale}, state), do: {:noreply, state}

  # The connection of a player ended (the Zone connection saves, or was killed): its players leave and are announced with 0x1805.
  def handle_info({:DOWN, _ref, :process, pid, _reason}, state),
    do: {:noreply, remove(state, fn handle -> state.players[handle].conn == pid end)}

  # Trapped exits of linked processes (none today) are ignored; the parent's exit is handled by GenServer.
  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}

  # Stopped in order: each connection saves the snapshot of its player and closes.
  @impl GenServer
  def terminate(reason, state) do
    if reason in [:normal, :shutdown] or match?({:shutdown, _}, reason) do
      Enum.each(state.players, fn
        {_handle, %Zone.Player{conn: conn} = player} when is_pid(conn) -> send(conn, {:cluster, {:map_stopped, player}})
        {_handle, _player} -> :ok
      end)
    end

    :ok
  end

  # choose = the handle and the next_handle after it, or a refusal
  defp enter_with(state, player, choose) do
    with {:ok, state} <- load_block_data(state),
         {:ok, {x, y}} <- mark(state, {player.x, player.y}),
         {:ok, handle, next_handle} <- choose.(state) do
      _ = if is_pid(player.conn), do: Process.monitor(player.conn)
      player = %{player | handle: handle, mode: 0, x: x, y: y, last_good: {x, y}}

      state = %{
        state
        | players: Map.put(state.players, handle, player),
          grid: put_grid(state.grid, player),
          next_handle: next_handle
      }

      {:reply, {:ok, player}, start_ticking(state)}
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  # a player in mode 1 with its mover stepped to now; the packets of the steps go out
  defp stepped(state, handle) do
    case state.players do
      %{^handle => %Zone.Player{mode: 1}} ->
        {state, deliveries} = advance(state, handle, Clock.monotonic_time(:millisecond))
        deliver(deliveries)
        {:ok, state, state.players[handle]}

      %{} ->
        :error
    end
  end

  # the checks of a pick-up (ground_item/3); the state is the one stepped/2 returns, also on a refusal
  defp pickable(state, handle, item_handle) do
    case stepped(state, handle) do
      {:ok, state, player} ->
        case pick_check(state, player, item_handle) do
          {:ok, item} -> {:ok, state, player, item}
          {:error, reason} -> {:error, state, reason}
        end

      :error ->
        {:error, state, :not_entered}
    end
  end

  defp pick_check(state, player, item_handle) do
    case state do
      %{ground_items: %{^item_handle => %GroundItem{} = item}} ->
        cond do
          not Zone.Sight.sees?(player, item) -> {:error, :not_pickable}
          dist2({player.x, player.y}, {item.x, item.y}) > @pick_reach2 -> {:error, :too_far}
          not GroundItem.may_pick_up?(item, player) -> {:error, :no_right}
          true -> {:ok, item}
        end

      %{players: %{^item_handle => _player}} ->
        {:error, :not_pickable}

      %{npc_index: %{^item_handle => _npc}} ->
        {:error, :not_pickable}

      %{} ->
        {:error, :unknown}
    end
  end

  defp near?(%Zone.Npc{x: nx, y: ny}, point), do: dist2({nx, ny}, point) <= @npc_reach2

  # -- movement (docs/technical/movement.md); each step returns {state, deliveries in order}

  # a request of a player in the world: the mover is stepped to the millisecond first (capture 45)
  defp movement(state, handle, check) do
    case state.players do
      %{^handle => %Zone.Player{mode: 0}} ->
        {:reply, :ok, state}

      %{^handle => %Zone.Player{}} ->
        now = Clock.monotonic_time(:millisecond)
        {state, stepped} = advance(state, handle, now)
        {state, answered} = check.(state, state.players[handle], now)
        deliver(stepped ++ answered)
        {:reply, :ok, state}

      %{} ->
        {:reply, {:error, :not_entered}, state}
    end
  end

  # sp_NC_ACT_MOVEWALK_CMD / sp_NC_ACT_MOVERUN_CMD (Z02 §2.2); the order bounds the line walk to the map
  defp check_move(state, player, kind, {_, _} = from, {tx, ty} = to, now) do
    pos = {player.x, player.y}
    b = state.block_data

    cond do
      from == to -> refuse(state, player)
      dist2(pos, from) >= @reach2 -> refuse(state, player)
      not BlockData.free_cell?(b, tx, ty) or not BlockData.free_cell?(b, player.x, player.y) -> refuse(state, player)
      BlockData.line_blocked?(b, pos, to, 2) -> refuse(state, player)
      true -> accept(state, player, kind, to, now)
    end
  end

  # a target at the server position leaves the direction and a running mover as they are
  defp accept(state, %Zone.Player{x: x, y: y} = player, kind, {tx, ty} = to, now) do
    {module, speed} =
      if kind == :walk, do: {ActSomeonemovewalkCmd, player.walk_speed}, else: {ActSomeonemoverunCmd, player.run_speed}

    player =
      if to == {x, y},
        do: player,
        else: %{player | dir: Mover.direction(tx - x, ty - y), mover: Mover.start({x, y}, to, speed, now)}

    # moveattr: the original sends leftover buffer bytes (Z02-B2)
    move = struct!(module, handle: player.handle, from_x: x, from_y: y, to_x: tx, to_y: ty, speed: speed, moveattr: 0)
    player = %{player | move: move, emoticon: @no_emote}
    state = put_player(state, player)
    {state, to_sight(state, player, [move])}
  end

  # sp_DoEmotion FUN_00458860, sp_NC_ACT_EMOTICONSTOP_CMD FUN_00458a70 (include self), sp_NC_ACT_JUMP_CMD
  # FUN_0045a250, sp_NC_ACT_CHANGEMODE_REQ FUN_00457560 (players in sight only); Z02 §2.4, §2.5, §4
  defp act(state, player, {:emote, id}) do
    with_self(state, %{player | emoticon: {id, 0}}, %ActSomeoneemoticonCmd{handle: player.handle, emoticon_id: id})
  end

  defp act(state, player, {:emote_stop, id, frame}) do
    packet = %ActSomeoneemoticonstopCmd{handle: player.handle, emoticon_id: id, emoticon_frame: frame}
    with_self(state, %{player | emoticon: {id, frame}}, packet)
  end

  defp act(state, player, :jump) do
    player = %{player | emoticon: @no_emote}
    state = put_player(state, player)
    {state, to_sight(state, player, [%ActSomeeonejumpCmd{handle: player.handle}])}
  end

  defp act(state, player, {:stance, s}) do
    player = %{player | stance: s, emoticon: @no_emote}
    state = put_player(state, player)
    {state, to_sight(state, player, [%ActSomeonechangemodeCmd{handle: player.handle, mode: s}])}
  end

  # so_ply_AdminCommand &hide / &show / &dimension (Z11 §3.1); the receivers of 0x1805 are those of the old layer
  defp act(state, player, :hide) do
    gone = to_sight(state, player, [%MapLogoutCmd{handle: player.handle}])
    state = put_player(state, %{player | sub_layer: 3})
    {state, gone ++ [{player, [%BatAbstateinformNoeffectCmd{abstate: @gm_hide, keep_time: @gm_hide_ms}]}]}
  end

  defp act(state, %Zone.Player{sub_layer: 3} = player, :show),
    do: with_self(state, %{player | sub_layer: 0}, %BatAbstateresetCmd{handle: player.handle, abstate: @gm_hide})

  defp act(state, _player, :show), do: {state, []}

  defp act(state, player, {:dimension, n}) do
    {put_player(state, %{player | dimension: n}), Zone.Sight.dimension(view(state), player, n)}
  end

  # sp_HPStoneUse FUN_00589180, sp_SPStoneUse FUN_00588a40 (Z30 §3); the original sends 0x240E / 0x240F one tick later
  defp act(state, %Zone.Player{character: c} = player, {:soul_stone, :hp, heal}) do
    hp = max(c.hp, min(c.hp + heal, player.max_hp))
    order = Bitwise.band(player.hp_order + 1, 0xFFFF)
    player = %{player | character: %{c | hp: hp}, hp_order: order}
    state = put_player(state, player)

    {state,
     to_sight(state, player, [%SoulstoneHpSomeoneuseCmd{player: player.handle}]) ++
       [{player, [%BatHpchangeCmd{hp: hp, order: order}]}]}
  end

  defp act(state, %Zone.Player{character: c} = player, {:soul_stone, :sp, heal}) do
    sp = max(c.sp, min(c.sp + heal, player.max_sp))
    player = %{player | character: %{c | sp: sp}}
    state = put_player(state, player)

    {state,
     to_sight(state, player, [%SoulstoneSpSomeoneuseCmd{player: player.handle}]) ++
       [{player, [%BatSpchangeCmd{sp: sp}]}]}
  end

  # ac_Sethp FUN_0041c9d0 / ac_Setsp FUN_0041cad0 (Z11 §4.4): clamped to 1 .. max (never 0: no death before
  # milestone 4). Z11 infers no packet; the capture shows 0x240E / 0x240F to the GM (capture-validation §20.3).
  defp act(state, player, {:set_hp, n}) do
    hp = max(1, min(n, player.max_hp))
    order = Bitwise.band(player.hp_order + 1, 0xFFFF)
    player = %{player | character: %{player.character | hp: hp}, hp_order: order}
    {put_player(state, player), [{player, [%BatHpchangeCmd{hp: hp, order: order}]}]}
  end

  defp act(state, player, {:set_sp, n}) do
    sp = max(1, min(n, player.max_sp))
    player = %{player | character: %{player.character | sp: sp}}
    {put_player(state, player), [{player, [%BatSpchangeCmd{sp: sp}]}]}
  end

  defp with_self(state, player, packet) do
    state = put_player(state, player)
    {state, [{player, [packet]} | to_sight(state, player, [packet])]}
  end

  # sp_NC_ACT_STOP_REQ (Z02 §2.3)
  defp check_stop(state, player, {lx, ly} = loc) do
    if dist2({player.x, player.y}, loc) < @reach2 and BlockData.free_cell?(state.block_data, lx, ly),
      do: stop_here(state, player),
      else: refuse(state, player)
  end

  # mm_Step FUN_004be7e0: every slice up to now, each with the block check and the sight rule
  defp advance(state, handle, now) do
    case state.players[handle] do
      %Zone.Player{mover: %Mover{} = mover} -> slices(state, handle, Mover.slices(mover, now), [])
      %Zone.Player{mover: :none} -> {state, []}
    end
  end

  defp slices(state, handle, [], acc) do
    case state.players[handle] do
      %Zone.Player{mover: %Mover{} = m} = p ->
        if(Mover.done?(m), do: {put_player(state, %{p | mover: :none}), acc}, else: {state, acc})

      %Zone.Player{mover: :none} ->
        {state, acc}
    end
  end

  defp slices(state, handle, [{applied, point} | rest], acc) do
    %Zone.Player{mover: mover} = player = state.players[handle]

    case block_check(state.block_data, player, point) do
      {:ok, last_good} ->
        player = %{player | last_good: last_good, mover: %{mover | applied: applied}}
        {state, deliveries} = state |> put_player(player) |> place(player, point)
        slices(state, handle, rest, acc ++ deliveries)

      :pull_back ->
        {state, deliveries} = pull_back(state, player)
        {state, acc ++ deliveries}
    end
  end

  # ShinePlayer::smo_BlockCheck FUN_004bec00 with sp_MoveFindEmpty FUN_004be4c0
  defp block_check(b, %Zone.Player{x: x, y: y} = player, {px, py}) do
    cond do
      not BlockData.blocked?(b, px, py) ->
        {:ok, {x, y}}

      dist2({x, y}, player.last_good) > @stuck2 ->
        probe(b, [{px + 10, py}, {px - 10, py}, {px, py + 10}, {px, py - 10}])

      true ->
        {:ok, player.last_good}
    end
  end

  # the first free probe becomes the last good position
  defp probe(b, probes) do
    case Enum.find(probes, fn {a, c} -> not BlockData.blocked?(b, a, c) end) do
      nil -> :pull_back
      probe -> {:ok, probe}
    end
  end

  # smo_StopBlockCheck FUN_004bee40: before every refusal
  defp stop_block_check(state, %Zone.Player{x: x, y: y} = player) do
    if {x, y} != player.last_good and BlockData.blocked?(state.block_data, x, y),
      do: pull_back(state, player),
      else: {state, []}
  end

  defp pull_back(state, player) do
    {state, placed} = place(state, player, player.last_good)
    {state, stopped} = stop_here(state, state.players[player.handle])
    player = state.players[player.handle]
    {state, placed ++ stopped ++ [{player, [%ActReinforceStopCmd{x: player.x, y: player.y}]}]}
  end

  # the stop goes to the players in sight, not to the player itself (capture 45)
  defp stop_here(state, player) do
    player = %{player | mover: :none, move: :none}
    state = put_player(state, player)
    {state, to_sight(state, player, [%ActSomeonestopCmd{handle: player.handle, x: player.x, y: player.y}])}
  end

  # a refusal does not stop a running mover
  defp refuse(state, player) do
    {state, pulled} = stop_block_check(state, player)
    player = state.players[player.handle]
    {state, pulled ++ [{player, [%ActMovefailAck{x: player.x, y: player.y}]}]}
  end

  defp place(state, %Zone.Player{handle: handle} = player, {x, y} = point) do
    deliveries = Zone.Sight.step(view(state), player, point)
    moved = %{player | x: x, y: y}
    grid = state.grid |> Zone.Grid.delete(handle, {player.x, player.y}) |> put_grid(moved)
    {%{state | players: Map.put(state.players, handle, moved), grid: grid}, deliveries}
  end

  defp put_player(state, %Zone.Player{handle: handle} = player),
    do: %{state | players: Map.put(state.players, handle, player)}

  defp to_sight(state, player, packets), do: state |> view() |> Zone.Sight.receivers(player) |> Enum.map(&{&1, packets})

  defp dist2({ax, ay}, {bx, by}), do: (ax - bx) * (ax - bx) + (ay - by) * (ay - by)

  defp remove(state, leaves?) do
    state =
      for {handle, player} <- state.players, leaves?.(handle), reduce: state do
        state ->
          broadcast(state, player, [%MapLogoutCmd{handle: handle}])

          %{
            state
            | players: Map.delete(state.players, handle),
              grid: Zone.Grid.delete(state.grid, handle, {player.x, player.y})
          }
      end

    if map_size(state.players) == 0, do: %{state | tick_ref: nil}, else: state
  end

  # The one "to players in sight" function, at the full radius, for the relays of later issues.
  defp broadcast(state, %Zone.Player{} = sender, packets), do: state |> to_sight(sender, packets) |> deliver()

  # The receivers of a passed line besides the speaker.
  defp others(:normal, state, player), do: state |> view() |> Zone.Sight.receivers(player)

  defp others(:shout, state, player),
    do: for({h, %Zone.Player{mode: 1} = p} <- state.players, h != player.handle, do: p)

  defp view(state),
    do: %{
      radius: state.radius,
      grid: state.grid,
      npcs: state.npc_index,
      players: state.players,
      items: state.ground_items
    }

  defp deliver(deliveries) do
    _ =
      for {%Zone.Player{conn: conn}, packets} <- deliveries,
          is_pid(conn),
          do: send(conn, {:cluster, {:packets, packets}})

    :ok
  end

  defp put_grid(grid, %{handle: handle, x: x, y: y}), do: Zone.Grid.put(grid, handle, {x, y})

  defp next_free(state) do
    with {:ok, handle} <- free_handle(state.players, state.next_handle, @first_handle..@last_handle, :full),
         do: {:ok, handle, if(handle == @last_handle, do: @first_handle, else: handle + 1)}
  end

  defp free_ground_handle(state),
    do: free_handle(state.ground_items, state.next_ground_handle, @first_ground_handle..@last_ground_handle, :pool_full)

  # The next handle of the range that is not a key of `taken`, from `next` on, wrapping to the first.
  defp free_handle(taken, next, first..last//1, full) do
    count = last - first + 1

    Enum.find_value(0..(count - 1), {:error, full}, fn i ->
      handle = first + rem(next - first + i, count)
      if not Map.has_key?(taken, handle), do: {:ok, handle}
    end)
  end

  # the spot of a ground item: the spiral around the dropper, no other ground item within the spacing (any dimension)
  defp ground_spot(state, %Zone.Player{x: x, y: y}) do
    free? = fn point ->
      state.grid
      |> Zone.Grid.query(point, @ground_spacing, 0)
      |> Enum.all?(&(not Map.has_key?(state.ground_items, &1)))
    end

    case Zone.Placement.place(state.block_data, {x, y}, @ground_spacing, free?) do
      {:ok, point} -> {:ok, point}
      :error -> {:error, :no_spot}
    end
  end

  # the right and the vanish of every ground item, in ascending handle order
  defp ground_tick(state, now) do
    for {handle, _item} <- Enum.sort(state.ground_items), reduce: {state, []} do
      {state, acc} ->
        {state, right} = right_ends(state, state.ground_items[handle], now)
        {state, vanished} = vanish(state, state.ground_items[handle], now)
        {state, acc ++ right ++ vanished}
    end
  end

  defp right_ends(state, %GroundItem{right: {:character, _id}, right_until: until} = item, now) when now >= until do
    item = %{item | right: :all}
    state = %{state | ground_items: Map.put(state.ground_items, item.handle, item)}
    {state, for(v <- Zone.Sight.viewers(view(state), item), do: {v, [GroundItem.brief(item, v)]})}
  end

  defp right_ends(state, %GroundItem{}, _now), do: {state, []}

  defp vanish(state, %GroundItem{vanish_at: at} = item, now) when now >= at do
    gone = for v <- Zone.Sight.viewers(view(state), item), do: {v, [%MapLogoutCmd{handle: item.handle}]}

    {remove_ground_item(state, item), gone}
  end

  defp vanish(state, %GroundItem{}, _now), do: {state, []}

  defp remove_ground_item(state, %GroundItem{} = item) do
    %{
      state
      | ground_items: Map.delete(state.ground_items, item.handle),
        grid: Zone.Grid.delete(state.grid, item.handle, {item.x, item.y})
    }
  end

  # shortcut: rejection sampling, not the quadtree of bd_FindEmptyCoord FUN_00438960 (Z09 §9.4); build the tree when
  # mob spawns need the same spots
  defp free_spot(nil, _draws), do: :error
  defp free_spot(_b, 0), do: :error

  defp free_spot(b, draws) do
    x = Random.uniform(div(b.bytes_per_row * 8 * 50, 8)) - 1
    y = Random.uniform(div(b.rows * 50, 8)) - 1
    if BlockData.blocked?(b, x, y), do: free_spot(b, draws - 1), else: {:ok, {x, y}}
  end

  # so_MapMarking, then so_MapMarkingAtDefaultCoord FUN_00466b50 (Z01 §5.3)
  defp mark(state, {x, y} = point) do
    with :error <- Zone.Placement.place(state.block_data, point),
         {rx, ry} <- state.regen,
         {:ok, placed} <- Zone.Placement.place(state.block_data, {rx, ry}) do
      Logger.info("Zone: map #{state.name}: no free cell around (#{x}, #{y}), placed at the regen point")
      {:ok, placed}
    else
      {:ok, placed} -> {:ok, placed}
      _failed -> {:error, :no_free_cell}
    end
  end

  defp load_block_data(%{block_data: nil} = state) do
    case GameData.BlockData.load(state.data_dir, state.name) do
      {:ok, data} ->
        Logger.info("Zone: map #{state.name}: block data loaded, #{byte_size(data.bits)} bytes")
        {:ok, %{state | block_data: data}}

      {:error, message} ->
        Logger.error("Zone: map #{state.name}: #{message}")
        {:error, :no_block_data}
    end
  end

  defp load_block_data(state), do: {:ok, state}

  defp start_ticking(%{tick_ref: nil} = state) do
    ref = make_ref()
    Clock.send_after(self(), {:tick, ref}, @tick_ms)
    %{state | tick_ref: ref, next_tick: Clock.monotonic_time(:millisecond) + @tick_ms}
  end

  defp start_ticking(state), do: state

  # a heal: a value at or above its maximum stays, else it rises by the gain up to the maximum
  defp raise_to(current, _gain, max) when current >= max, do: current
  defp raise_to(current, gain, max), do: min(current + gain, max)
end
