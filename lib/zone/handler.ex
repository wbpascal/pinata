defmodule Zone.Handler do
  @moduledoc """
  Packet handler of the Zone part: the map login `0x1801` (flow: `docs/technical/flows/enter-world.md`) and the map
  entry up to `0x1803` (flow: `docs/technical/flows/map-entry.md`).

  First the Client data check: the 49 checksums of the packet against `GameData.client_checksums/0`. The first
  difference answers `0x1804 {0x147, index}` and closes the connection; the reservation stays. Then one call to the
  WorldManager session with the handle (`Cluster.Sessions.redeem/2`) redeems the map-login ticket. A refusal answers
  `0x1804` with the code of the original WorldManager (Z01-B1 fixed) and closes the connection. From an accepted
  map login on the connection monitors the session and closes when it ends.

  An accepted map login (a first entry and the new connection of a map change) reads the item instances of inventory
  and equipment and the cen (`Zone.Items.load/3`) into the field `items` of the state, loads the character at a
  first entry (`Persistence.load_character/3`), builds its `Zone.Player` with the equipment look of the item state,
  enters it into the map instance (mode 0, `Zone.Presence.enter/3`) and sends the burst of `Zone.MapEntry.login/2`,
  with the real `0x1047` of boxes 9 and 8. An instance of an unknown item or with unreadable attributes is not sent;
  each kind writes one `warning` line with its count (`map login: character <id>: <n> item instances of unknown
  items not sent`, `… with unreadable attributes not sent`). The field `items` is set at each map login and never
  cleared; a map change on the same connection (`0x1809`) keeps it. Any failure
  there answers `0x1804 {0x142, 0xFF}` and closes with one `warning` line; a map instance that dies during the entry
  closes with `map instance lost` and no `0x1804`, one that does not answer it in 5 s closes with
  `map instance did not answer` and no `0x1804` (its monitor of the connection removes a late entry). From then on the connection keeps a `Zone.Presence` for the map
  entry (map instance, handle, world number, character id, name, admin level, time of the entry), not the player;
  level, map and position are read from the live player on the map instance at the moment of use. Every call to the
  map instance goes through `Zone.Presence`. On `0x1803` the player becomes visible (mode 1), the
  Zone sends the burst of `Zone.MapEntry.login_complete/1` and the WorldManager session sends its own
  (`Cluster.Sessions.map_login_done/1`). `0x200B` before the world is accepted without an answer; `0x302C` and `0x3020` get the
  empty answers of `Zone.MapEntry.Placeholders`.

  The leave path (flow: `docs/technical/flows/leave-world.md`, `Zone.Presence.leave/1`): the player is removed from
  the map instance and saved, with the play minutes since the map entry and the logout time. It runs when the session
  asks (`0x0C18 {1}`, `Cluster.Sessions.leave_world/1`; the connection stays open in step `:left`) and when the
  connection ends for any reason but a kill (`terminate/1`): the client closed it, the session ended or was replaced,
  or the listener stopped. A map instance stopped in order sends a snapshot of the player; the connection saves it,
  then closes. A lost map instance (the `:DOWN`, or any request that finds it dead) closes the connection with
  `map instance lost`, saves nothing and writes the game log row `world_lost` (`map_lost`) in `terminate/1`; a leave
  that finds it dead writes `save at leave failed: character <id>, map instance lost` and the row `world_lost`. A
  map instance that is alive but does not answer a request in 5 s closes the connection with
  `map instance did not answer` (`warning`); the connection keeps its presence, so the leave of `terminate/1`
  removes and saves the player if the map instance answers that call, and writes
  `save at leave failed: character <id>, map instance did not answer` and the game log row `world_lost` if not. A
  map change whose removal of the player got no answer (`Zone.Presence.removal_timeout/0`) is the exception: the connection saves the leave
  itself, writes the leave line and closes with `map instance did not answer`. From `0x1803` on the player is auto-saved every
  10 minutes; a failed auto-save writes an `error` line and the player stays. `0x1071` and `0x1072` are accepted
  without effect: there are no logout timers.

  Sight (flow: `docs/technical/flows/sight.md`): in the world, `0x1C01` asks the map instance for the appear packet
  of an object (`Zone.MapInstance.inform/3`); the client's own handle field is ignored and an object out of sight,
  unknown or the requester itself gets no answer. The packets the map instance pushes for this player
  (`{:cluster, {:packets, packets}}`: appears, disappears, `0x1805`, chat lines) are sent in the world and dropped
  before.

  Movement (flow: `docs/technical/flows/movement.md`): in the world, `0x2017` walk, `0x2019` run and `0x2012` stop go
  to the map instance (`Zone.MapInstance.move/5`, `stop/3`), which checks them against the server position and the
  block data. The calls go through `Zone.Presence`; `Zone.MapInstance` states in its specs how the caller's packets
  of each operation arrive. Before the world these packets get no answer.

  Chat (flow: `docs/technical/flows/chat.md`): in the world, `0x2001` (normal chat) and `0x201E` (shout) go to the
  map instance (`Zone.MapInstance.chat/4`), which checks them with `Zone.Chat` and relays `0x2002` to the speaker and
  the players in sight, or `0x201F` to every player of the map; a refusal is silent, a spam block answers `0x0848`.
  A `0x2001` line starting with `&` is a GM command and never shown as chat (see "Flows"). A line with more
  than 76 item links is dropped with an `info` line (above it the relayed `0x201F` can exceed the frame limit). A
  chat packet before `0x1803` is ignored. `0x082F` (in `:loading` and `:in_world`) is answered with
  `0x0830 {ShoutLevel, ShoutDelay}`, which the 2016 client ignores (Z01-B5). Absent until their milestones: the GM
  chat ban and the GM colour bit (7), font and balloon colours (9), the pet keyword (9), Lua chat triggers (10), the
  chat-title counter `0x6006` (6), the megaphone `0x204B` (6), party chat (6).

  Actions (flow: `docs/technical/flows/actions.md`): in the world, `0x2020` emote, `0x2022` emote stop, `0x2024`
  jump and `0x2008` stance go to the map instance (`Zone.MapInstance.action/3`), which relays `0x2021` / `0x2023` to
  the player and the players in sight, `0x2025` / `0x2009` to the players in sight. An emote id without an
  `ActionViewInfo` row, a charged emote (`eActionType` 2) through `0x2020`, and a stance other than 1 or 2 are
  ignored with an `info` line; the connection stays open. Before `0x1803` the four packets are ignored. Absent until
  their milestones: the gamble-game refusal of `0x2020`, `CancelOnAction`, charged emotes `0x2067` (9), the pet
  dance (9), the tent shape of `0x2008`, the Lua jump triggers (10), the quest hook (5).

  Flows (rule: `docs/technical/flow-modules.md`, behaviour `Zone.Flow`): the map change (gate menu, server menu
  answer, town portal, `&linkto`; `Zone.Link`, flow: `docs/technical/flows/map-change.md`), the GM commands
  (`Zone.GmCommand`, flow: `docs/technical/flows/gm-commands.md`; its item and money commands `&makeitem`,
  `&getmoney` and `&cleariv` are the first item flows and change `items`) and the NPC menu with the open NPC (the click
  `0x200A`, the answer `0x201D`, the end of trade `0x200B` in the world, and the range check of the open NPC on every
  move and stop; `Zone.NpcMenu`, flow: `docs/technical/flows/npc-menu.md`), drop and destroy (`0x3007`, `0x3C02`;
  `Zone.Drop`, flow: `docs/technical/flows/ground-items.md`), pick-up (`0x3009`; `Zone.PickUp`, same flow page), soul
  stones (`0x5001` / `0x5002`, `0x5007` / `0x5009`; `Zone.SoulStone`, flow: `docs/technical/flows/soul-stones.md`), the
  shop (`0x3003`, `0x3006`; `Zone.ShopTrade`, flow: `docs/technical/flows/shop.md`), the buy-back (`0x3059`;
  `Zone.BuyBack`, flow: `docs/technical/flows/buy-back.md`), the rename item (`0xB410`; `Zone.RenameItem`, flow:
  `docs/technical/flows/character-rename.md`), item moves (`0x300B`, `0x300D`; `Zone.ItemMove`, flow:
  `docs/technical/flows/item-move.md`), item use (`0x3015`, `0x3019`; `Zone.ItemUse`, flow:
  `docs/technical/flows/item-use.md`), the auto-arrange (`0x304A`; `Zone.Arrange`, flow:
  `docs/technical/flows/auto-arrange.md`), equipment (`0x300F`, `0x3010`, `0x3012`; `Zone.Equip`, flow:
  `docs/technical/flows/equipment.md`) and the account storage (the click on a `StoreManager`, `0x301C`, `0x301E`;
  `Zone.Storage`, flow: `docs/technical/flows/storage.md`) live in their flow modules. A purchase the database cannot
  write answers `0x3004 {0x206}` and the connection stays open. The handler dispatches by step and packet type to
  `packet/2` of the flow, runs a `{:perform, {tag, request}}` through `perform/1` of the flow and hands the tagged
  result to its `result/2`; it names no request and no result of a flow. A `{:error, :map_lost}` of any flow closes
  the connection with `map instance lost`, a `{:error, :map_timeout}` with `map instance did not answer` (then
  `terminate/1` leaves and saves). A `{:error, {:removal_timeout, outcome}}` of a map change writes the line of the
  leave the connection saved itself, then closes with `map instance did not answer`; `terminate/1` then has nothing to
  leave.

  Removal (flow: `docs/technical/flows/item-removal.md`): after every `0x1803` the KQ items of the inventory and the
  equipment are removed, and a per-minute check (`{:timer, :expiry}`, the field `expiry_timer?`) removes the expired
  instances; both live in `Zone.Removal`, which the server starts (no `packet/2`). A kick of this connection's
  character (`{:cluster, :kicked}` from the session) closes the connection; `terminate/1` saves the player.
  """

  @behaviour Net.Handler

  alias Proto.Packets.ActChangemodeReq
  alias Proto.Packets.ActChatReq
  alias Proto.Packets.ActEmoticonCmd
  alias Proto.Packets.ActEmoticonstopCmd
  alias Proto.Packets.ActEndoftradeCmd
  alias Proto.Packets.ActJumpCmd
  alias Proto.Packets.ActMoverunCmd
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.ActNpcmenuopenAck
  alias Proto.Packets.ActMovewalkCmd
  alias Proto.Packets.ActShoutCmd
  alias Proto.Packets.ActStopReq
  alias Proto.Packets.BriefinfoInformCmd
  alias Proto.Packets.CharLogoutcancelCmd
  alias Proto.Packets.CharLogoutreadyCmd
  alias Proto.Packets.ItemAutoArrangeInvenReq
  alias Proto.Packets.ItemBuyReq
  alias Proto.Packets.ItemAccountStorageCloseCmd
  alias Proto.Packets.ItemChargedinvenopenReq
  alias Proto.Packets.ItemDepositReq
  alias Proto.Packets.ItemRelocReq
  alias Proto.Packets.ItemDropReq
  alias Proto.Packets.ItemEquipReq
  alias Proto.Packets.ItemPickReq
  alias Proto.Packets.ItemRepurchaseReq
  alias Proto.Packets.ItemRingequipReq
  alias Proto.Packets.ItemUnequipReq
  alias Proto.Packets.ItemRewardinvenopenReq
  alias Proto.Packets.ItemSellReq
  alias Proto.Packets.ItemSplitReq
  alias Proto.Packets.ItemUseabortCmd
  alias Proto.Packets.ItemWithdrawReq
  alias Proto.Packets.ItemUseReq
  alias Proto.Packets.MapLogincompleteCmd
  alias Proto.Packets.MapLoginfailAck
  alias Proto.Packets.MapLoginReq
  alias Proto.Packets.MapTownportalReq
  alias Proto.Packets.MenuServermenuAck
  alias Proto.Packets.MiscServerparameterAck
  alias Proto.Packets.MiscServerparameterReq
  alias Proto.Packets.SoulstoneHpBuyReq
  alias Proto.Packets.SoulstoneHpUseReq
  alias Proto.Packets.SoulstoneSpBuyReq
  alias Proto.Packets.SoulstoneSpUseReq
  alias Proto.Packets.UserConnectionChangeCharIdItemUseReq
  alias Zone.MapEntry.Placeholders

  # above it the relayed 0x201F can exceed the frame limit of Net.Connection
  @max_item_links 76

  # The tags of the results of map instance calls that the handler answers itself on :map_lost, :map_timeout and
  # :removal_timeout.
  @map_call_tags [
    :login_completed,
    :informed,
    :moved,
    :chatted,
    :map_change,
    :gm,
    :npc,
    :drop,
    :pick_up,
    :soul_stone,
    :shop,
    :buy_back,
    :item_use,
    :item_move,
    :storage,
    :arrange,
    :equip,
    :removal
  ]

  @enforce_keys [:checksums]
  defstruct [
    :checksums,
    step: :login,
    session: :none,
    entry: :none,
    presence: :none,
    lost: :none,
    items: :none,
    menu: :none,
    npc: :none,
    buy_back: %{next: 0, entries: []},
    stone_timers: %{hp: :none, sp: :none},
    cooldowns: %{},
    arranged_at: :none,
    auto_save?: false,
    expiry_timer?: false
  ]

  @type t :: %__MODULE__{
          checksums: [GameData.ClientData.checksum()],
          step: :login | :loading | :in_world | :left,
          session: :none | pid(),
          entry: :none | Cluster.Reservation.Entry.t(),
          presence: :none | Zone.Presence.t(),
          lost: :none | Zone.Presence.t(),
          items: :none | Zone.Items.t(),
          menu: :none | Zone.Link.menu() | Zone.Drop.menu(),
          npc: :none | Zone.NpcMenu.t(),
          buy_back: Zone.BuyBack.t(),
          stone_timers: Zone.SoulStone.timers(),
          cooldowns: Zone.ItemUse.cooldowns(),
          arranged_at: :none | integer(),
          auto_save?: boolean(),
          expiry_timer?: boolean()
        }

  @impl Net.Handler
  def init(_settings), do: %__MODULE__{checksums: GameData.client_checksums()}

  @impl Net.Handler
  def handle_packet(%__MODULE__{step: :login} = state, %MapLoginReq{wm_handle: h, char_name: name, checksums: theirs}) do
    case GameData.ClientData.first_difference(state.checksums, theirs) do
      {index, table, ours, client} ->
        {state,
         [
           {:send, %MapLoginfailAck{error: 0x147, wrong_data_file_index: index}},
           {:close, :warning,
            "Client data check failed: character #{inspect(name)}, table #{table}, server #{ours}, client #{inspect(client)}"}
         ]}

      :none ->
        {state, [{:perform, {:redeem, h, name}}]}
    end
  end

  def handle_packet(%__MODULE__{step: :loading, presence: %Zone.Presence{} = p} = state, %MapLogincompleteCmd{}),
    do: {state, [{:perform, {:login_complete, p, state.session, state.auto_save?}}]}

  # The NPC flow (Zone.NpcMenu): click, NPC menu answer, end of trade.
  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{}} = state, %ActEndoftradeCmd{} = packet),
    do: Zone.NpcMenu.packet(state, packet)

  # Accepted without an answer, as the original after a map login (issue 88).
  def handle_packet(%__MODULE__{step: :loading} = state, %ActEndoftradeCmd{}), do: {state, []}

  def handle_packet(%__MODULE__{step: step} = state, %ItemRewardinvenopenReq{}) when step in [:loading, :in_world],
    do: {state, [{:send, Placeholders.reward_inventory()}]}

  def handle_packet(%__MODULE__{step: step} = state, %ItemChargedinvenopenReq{}) when step in [:loading, :in_world],
    do: {state, [{:send, Placeholders.charged_inventory()}]}

  # Accepted without effect: no logout timers (issue 94).
  def handle_packet(%__MODULE__{step: step} = state, %CharLogoutreadyCmd{}) when step in [:loading, :in_world],
    do: {state, []}

  def handle_packet(%__MODULE__{step: step} = state, %CharLogoutcancelCmd{}) when step in [:loading, :in_world],
    do: {state, []}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %BriefinfoInformCmd{handle: h}),
      do: {state, [{:perform, {:inform, p, h}}]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActMovewalkCmd{} = m),
    do: {state, [{:perform, {:move, p, :walk, {m.from_x, m.from_y}, {m.to_x, m.to_y}}} | Zone.NpcMenu.watch(state)]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActMoverunCmd{} = m),
    do: {state, [{:perform, {:move, p, :run, {m.from_x, m.from_y}, {m.to_x, m.to_y}}} | Zone.NpcMenu.watch(state)]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActStopReq{x: x, y: y}),
    do: {state, [{:perform, {:stop, p, {x, y}}} | Zone.NpcMenu.watch(state)]}

  # A line starting with & is a GM command, checked before every chat rule; never shown as chat.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ActChatReq{content: "&" <> _} = packet
      ),
      do: Zone.GmCommand.packet(state, packet)

  def handle_packet(%__MODULE__{step: :in_world} = state, %ActChatReq{item_link_count: n}) when n > @max_item_links,
    do: {state, [{:log, :info, "chat dropped: #{n} item links"}]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActChatReq{} = req),
    do: {state, [{:perform, {:chat, p, :normal, line(req)}}]}

  def handle_packet(%__MODULE__{step: :in_world} = state, %ActShoutCmd{item_link_count: n}) when n > @max_item_links,
    do: {state, [{:log, :info, "shout dropped: #{n} item links"}]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActShoutCmd{} = req),
    do: {state, [{:perform, {:chat, p, :shout, line(req)}}]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{}} = state, %ActNpcclickCmd{} = packet),
    do: Zone.NpcMenu.packet(state, packet)

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{}} = state, %ActNpcmenuopenAck{} = packet),
    do: Zone.NpcMenu.packet(state, packet)

  # The drop flow (Zone.Drop): drop request, the answer to an item menu.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemDropReq{} = packet
      ),
      do: Zone.Drop.packet(state, packet)

  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}, menu: {:item, _kind, _i, _at}} =
          state,
        %MenuServermenuAck{} = packet
      ),
      do: Zone.Drop.packet(state, packet)

  # The pick-up flow (Zone.PickUp).
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemPickReq{} = packet
      ),
      do: Zone.PickUp.packet(state, packet)

  # The map change flow (Zone.Link): server menu answer, town portal; the gate click comes through Zone.NpcMenu.

  def handle_packet(%__MODULE__{step: :in_world} = state, %MenuServermenuAck{} = packet),
    do: Zone.Link.packet(state, packet)

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{}} = state, %MapTownportalReq{} = packet),
    do: Zone.Link.packet(state, packet)

  def handle_packet(%__MODULE__{step: :loading} = state, %MapTownportalReq{} = packet),
    do: Zone.Link.packet(state, packet)

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActEmoticonCmd{
        emoticon_id: id
      }) do
    case GameData.fetch(GameData.ActionViewInfo, id) do
      # a charged emote plays through an item (milestone 9)
      {:ok, %{action_type: 2}} -> {state, [{:log, :info, "emote ignored: charged emote #{id}"}]}
      {:ok, _row} -> {state, [{:perform, {:action, p, {:emote, id}}}]}
      :error -> {state, [{:log, :info, "emote ignored: unknown id #{id}"}]}
    end
  end

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActEmoticonstopCmd{} = e) do
    case GameData.fetch(GameData.ActionViewInfo, e.emoticon_id) do
      {:ok, _row} ->
        {state, [{:perform, {:action, p, {:emote_stop, e.emoticon_id, e.emoticon_frame}}}]}

      :error ->
        {state, [{:log, :info, "emote stop ignored: unknown id #{e.emoticon_id}"}]}
    end
  end

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActJumpCmd{}),
    do: {state, [{:perform, {:action, p, :jump}}]}

  def handle_packet(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActChangemodeReq{mode: mode})
      when mode in [1, 2],
      do: {state, [{:perform, {:action, p, {:stance, mode}}}]}

  def handle_packet(%__MODULE__{step: :in_world} = state, %ActChangemodeReq{mode: mode}),
    do: {state, [{:log, :info, "stance ignored: mode #{mode}"}]}

  # The soul stone flow (Zone.SoulStone): purchase and use; the window comes through Zone.NpcMenu.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %module{} = packet
      )
      when module in [SoulstoneHpBuyReq, SoulstoneSpBuyReq, SoulstoneHpUseReq, SoulstoneSpUseReq],
      do: Zone.SoulStone.packet(state, packet)

  # The item use flow (Zone.ItemUse): use, abort.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemUseReq{} = packet
      ),
      do: Zone.ItemUse.packet(state, packet)

  def handle_packet(%__MODULE__{step: :in_world} = state, %ItemUseabortCmd{} = packet),
    do: Zone.ItemUse.packet(state, packet)

  def handle_packet(%__MODULE__{step: step} = state, %MiscServerparameterReq{}) when step in [:loading, :in_world],
    do: {state, [{:perform, :server_parameters}]}

  # The shop flow (Zone.ShopTrade): purchase and sale at the open merchant.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemBuyReq{} = packet
      ),
      do: Zone.ShopTrade.packet(state, packet)

  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemSellReq{} = packet
      ),
      do: Zone.ShopTrade.packet(state, packet)

  # The buy-back flow (Zone.BuyBack): the buy-back request; the list changes with the sales of Zone.ShopTrade.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemRepurchaseReq{} = packet
      ),
      do: Zone.BuyBack.packet(state, packet)

  # The rename item flow (Zone.RenameItem); in the loading step it answers 0x20B1.
  def handle_packet(%__MODULE__{step: :loading} = state, %UserConnectionChangeCharIdItemUseReq{} = packet),
    do: Zone.RenameItem.packet(state, packet)

  def handle_packet(
        %__MODULE__{step: :in_world, items: %Zone.Items{}} = state,
        %UserConnectionChangeCharIdItemUseReq{} = packet
      ),
      do: Zone.RenameItem.packet(state, packet)

  # The item moves (Zone.ItemMove): refused while loading, checked against the item state in the world.
  def handle_packet(%__MODULE__{step: step, items: %Zone.Items{}} = state, %ItemRelocReq{} = packet)
      when step in [:loading, :in_world],
      do: Zone.ItemMove.packet(state, packet)

  def handle_packet(%__MODULE__{step: step, items: %Zone.Items{}} = state, %ItemSplitReq{} = packet)
      when step in [:loading, :in_world],
      do: Zone.ItemMove.packet(state, packet)

  # The equipment flow (Zone.Equip): equip, ring equip and unequip; refused while loading.
  def handle_packet(%__MODULE__{step: :loading, items: %Zone.Items{}} = state, %module{} = packet)
      when module in [ItemEquipReq, ItemRingequipReq, ItemUnequipReq],
      do: Zone.Equip.packet(state, packet)

  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %module{} = packet
      )
      when module in [ItemEquipReq, ItemRingequipReq, ItemUnequipReq],
      do: Zone.Equip.packet(state, packet)

  # The auto-arrange (Zone.Arrange): refused while loading, checked against the live player in the world.
  def handle_packet(%__MODULE__{step: :loading, items: %Zone.Items{}} = state, %ItemAutoArrangeInvenReq{} = packet),
    do: Zone.Arrange.packet(state, packet)

  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %ItemAutoArrangeInvenReq{} = packet
      ),
      do: Zone.Arrange.packet(state, packet)

  # The account storage (Zone.Storage): deposit and withdraw of cen.
  def handle_packet(
        %__MODULE__{step: :in_world, presence: %Zone.Presence{}, items: %Zone.Items{}} = state,
        %module{} = packet
      )
      when module in [ItemDepositReq, ItemWithdrawReq],
      do: Zone.Storage.packet(state, packet)

  # accepted without effect: the client sends it with 0x200B at every close; the open NPC is the state (issue 166)
  def handle_packet(%__MODULE__{step: step} = state, %ItemAccountStorageCloseCmd{}) when step in [:loading, :in_world],
    do: {state, []}

  def handle_packet(state, _packet), do: {state, []}

  @impl Net.Handler
  def handle_info(state, {:redeemed, {:ok, pid, %Cluster.Reservation.Entry{} = entry}}),
    do:
      {%{state | session: pid, entry: entry},
       [
         {:log, :info, "map login accepted: character #{entry.character_id}, map #{entry.map}"},
         {:perform, {:enter, entry}}
       ]}

  # Z01-B1 fixed: the refusal carries the real code.
  def handle_info(state, {:redeemed, {:error, reason}}),
    do:
      {state,
       [
         {:send, %MapLoginfailAck{error: code(reason), wrong_data_file_index: 0xFF}},
         {:close, :info, "map login refused: " <> text(reason)}
       ]}

  def handle_info(state, {:entered, {:ok, presence, player, items}}) do
    sends = for p <- Zone.MapEntry.login(player, items), do: {:send, p}
    {%{state | step: :loading, presence: presence, items: items}, skipped_lines(presence, items) ++ sends}
  end

  # No 0x1804: as before the guard, when the connection crashed there.
  def handle_info(state, {:entered, {:error, :map_lost}}), do: lost(state)
  # No 0x1804 either; a late entry is removed by the map instance's monitor of this connection.
  def handle_info(state, {:entered, {:error, :map_timeout}}), do: timed_out(state)

  # 0x142: the original's code when the player cannot be placed on the map.
  def handle_info(state, {:entered, {:error, reason}}),
    do:
      {state,
       [
         {:send, %MapLoginfailAck{error: 0x142, wrong_data_file_index: 0xFF}},
         {:close, :warning, "map entry failed: " <> entry_text(reason)}
       ]}

  # Any request that found the map instance dead: one close, nothing sent.
  def handle_info(state, {tag, {:error, :map_lost}}) when tag in @map_call_tags, do: lost(state)

  # Any request the map instance did not answer in time: one close; the presence stays, terminate/1 leaves and saves.
  def handle_info(state, {tag, {:error, :map_timeout}}) when tag in @map_call_tags, do: timed_out(state)

  # A removal the map instance did not answer (Zone.Presence.removal_timeout/0): the connection has made the leave
  # itself. The leave line, then the one close; the presence ends here, so terminate/1 does not leave again.
  def handle_info(
        %__MODULE__{presence: %Zone.Presence{} = p} = state,
        {tag, {:error, {:removal_timeout, outcome}}}
      )
      when tag in @map_call_tags,
      do:
        {%{state | step: :left, presence: :none, menu: :none, npc: :none},
         left(outcome, p) ++ [{:close, :warning, "map instance did not answer"}]}

  # the cooldowns of item use end at every 0x1803 (Zone.ItemUse); the KQ items go after the burst (Zone.Removal)
  def handle_info(state, {:login_completed, {:ok, packets}}) do
    {state, removal} = Zone.Removal.login_complete(%{state | step: :in_world, auto_save?: true, cooldowns: %{}})
    {state, for(p <- packets, do: {:send, p}) ++ removal}
  end

  def handle_info(state, {:login_completed, {:error, :not_entered}}),
    do: {state, [{:close, :warning, "map login complete failed: not on the map"}]}

  def handle_info(state, {:informed, {:ok, packets}}), do: {state, for(p <- packets, do: {:send, p})}
  def handle_info(state, {:moved, {:ok, packets}}), do: {state, for(p <- packets, do: {:send, p})}
  def handle_info(state, {:chatted, {:ok, packets}}), do: {state, for(p <- packets, do: {:send, p})}

  # The flows: the result goes back to the module that performed the request (docs/technical/flow-modules.md).
  def handle_info(state, {:map_change, result}), do: Zone.Link.result(state, result)
  def handle_info(state, {:gm, result}), do: Zone.GmCommand.result(state, result)
  def handle_info(state, {:npc, result}), do: Zone.NpcMenu.result(state, result)
  def handle_info(state, {:soul_stone, result}), do: Zone.SoulStone.result(state, result)
  def handle_info(state, {:shop, result}), do: Zone.ShopTrade.result(state, result)
  def handle_info(state, {:buy_back, result}), do: Zone.BuyBack.result(state, result)
  def handle_info(state, {:rename_item, result}), do: Zone.RenameItem.result(state, result)
  def handle_info(state, {:item_use, result}), do: Zone.ItemUse.result(state, result)
  def handle_info(state, {:item_move, result}), do: Zone.ItemMove.result(state, result)
  def handle_info(state, {:storage, result}), do: Zone.Storage.result(state, result)
  def handle_info(state, {:arrange, result}), do: Zone.Arrange.result(state, result)
  def handle_info(state, {:drop, result}), do: Zone.Drop.result(state, result)
  def handle_info(state, {:pick_up, result}), do: Zone.PickUp.result(state, result)
  def handle_info(state, {:equip, result}), do: Zone.Equip.result(state, result)
  def handle_info(state, {:removal, result}), do: Zone.Removal.result(state, result)

  def handle_info(state, {:server_parameters, %{level: level, delay_s: delay}}),
    do: {state, [{:send, %MiscServerparameterAck{shout_level: level, shout_delay: delay}}]}

  def handle_info(state, {:server_parameters, :off}),
    do: {state, [{:log, :debug, "0x082F not answered: ShoutLevel or ShoutDelay missing in ChrCommon"}]}

  # a player not yet in the world (mode 0) receives nothing
  def handle_info(%__MODULE__{step: :in_world} = state, {:cluster, {:packets, packets}}),
    do: {state, for(p <- packets, do: {:send, p})}

  def handle_info(state, {:cluster, {:packets, _packets}}), do: {state, []}

  def handle_info(%__MODULE__{session: pid} = state, {:down, pid}), do: {state, [{:close, :info, "session ended"}]}
  def handle_info(%__MODULE__{presence: %Zone.Presence{map: pid}} = state, {:down, pid}), do: lost(state)
  def handle_info(state, {:down, _other}), do: {state, []}

  # The snapshot the map sent is saved at once, then the connection closes.
  def handle_info(%__MODULE__{step: step, presence: %Zone.Presence{} = p} = state, {:cluster, {:map_stopped, player}})
      when step in [:loading, :in_world],
      do: {state, [{:perform, {:leave_stopped, p, player}}]}

  def handle_info(state, {:cluster, {:map_stopped, _player}}), do: {state, []}

  # the snapshot is saved; the save line comes before the close line
  def handle_info(state, {:stopped, lines}),
    do:
      {%{state | step: :left, presence: :none, menu: :none, npc: :none},
       lines ++ [{:close, :info, "map instance stopped"}]}

  def handle_info(state, {:cluster, :session_replaced}), do: {state, [{:close, :info, "session replaced"}]}
  def handle_info(state, {:cluster, :kicked}), do: {state, [{:close, :info, "kicked"}]}

  def handle_info(%__MODULE__{step: :in_world, presence: %Zone.Presence{} = p} = state, {:timer, :auto_save}),
    do: {state, [{:perform, {:auto_save, p}}]}

  # the per-minute check of expired items (Zone.Removal)
  def handle_info(state, {:timer, :expiry}), do: Zone.Removal.timer(state)

  # the queue timer of a soul stone use (Zone.SoulStone)
  def handle_info(state, {:timer, {:soul_stone, kind}}) when kind in [:hp, :sp], do: Zone.SoulStone.timer(state, kind)

  # not in world (a 0x1809 in progress): the next 0x1803 arms the timer again
  def handle_info(state, {:timer, :auto_save}), do: {%{state | auto_save?: false}, []}

  def handle_info(state, {:auto_saved, _id, :ok}), do: {state, []}
  def handle_info(state, {:auto_saved, _id, {:error, :map_lost}}), do: lost(state)
  def handle_info(state, {:auto_saved, _id, {:error, :map_timeout}}), do: timed_out(state)

  def handle_info(state, {:auto_saved, id, {:error, {:save, reason}}}),
    do: {state, [{:log, :error, "auto-save failed: character #{id}, " <> save_text(reason)}]}

  def handle_info(state, {:auto_saved, id, {:error, :not_on_map}}),
    do: {state, [{:log, :error, "auto-save failed: character #{id}, " <> save_text(:not_on_map)}]}

  def handle_info(state, {:left, lines}), do: {%{state | step: :left, presence: :none}, lines}

  # The session leaves the world (0x0C18 {1}); the reply goes out after the save.
  @impl Net.Handler
  def handle_call(%__MODULE__{step: step, presence: %Zone.Presence{} = p} = state, :leave)
      when step in [:loading, :in_world],
      do: {:ok, state, [{:perform, {:leave, p}}]}

  def handle_call(state, :leave), do: {:ok, state, []}

  @impl Net.Handler
  def terminate(%__MODULE__{step: step, presence: %Zone.Presence{} = p}) when step in [:loading, :in_world],
    do: left(Zone.Presence.leave(p), p)

  # the map instance died: terminate/1 writes the game log row world_lost of the stay
  def terminate(%__MODULE__{lost: %Zone.Presence{} = p}) do
    :ok = Zone.Presence.lost(p, :map_lost)
    []
  end

  def terminate(_state), do: []

  @impl Net.Handler
  def perform({:redeem, h, name}) do
    result = Cluster.Sessions.redeem(h, name)

    _ =
      with {:ok, pid, entry} <- result do
        _ = Process.monitor(pid)
        Cluster.Sessions.join(entry.user_no)
      end

    {:redeemed, result}
  end

  def perform({:enter, entry}), do: {:entered, Zone.Presence.enter(entry, address(), self())}

  def perform({:login_complete, p, session, timer?}) do
    result = Zone.Presence.login_complete(p)

    _ =
      with {:ok, _packets} <- result do
        :ok = Cluster.Sessions.map_login_done(session)
        # after 0x1809 the timer of the first 0x1803 runs on
        if not timer?, do: auto_save_timer()
      end

    {:login_completed, result}
  end

  def perform({:auto_save, p}) do
    _ = auto_save_timer()
    {:auto_saved, p.character_id, Zone.Presence.auto_save(p)}
  end

  def perform({:leave, p}), do: {:left, left(Zone.Presence.leave(p), p)}
  def perform({:leave_stopped, p, snapshot}), do: {:stopped, left(Zone.Presence.leave_stopped(p, snapshot), p)}

  def perform({:map_change, request}), do: {:map_change, Zone.Link.perform(request)}
  def perform({:gm, request}), do: {:gm, Zone.GmCommand.perform(request)}
  def perform({:npc, request}), do: {:npc, Zone.NpcMenu.perform(request)}
  def perform({:soul_stone, request}), do: {:soul_stone, Zone.SoulStone.perform(request)}
  def perform({:shop, request}), do: {:shop, Zone.ShopTrade.perform(request)}
  def perform({:buy_back, request}), do: {:buy_back, Zone.BuyBack.perform(request)}
  def perform({:rename_item, request}), do: {:rename_item, Zone.RenameItem.perform(request)}
  def perform({:item_use, request}), do: {:item_use, Zone.ItemUse.perform(request)}
  def perform({:item_move, request}), do: {:item_move, Zone.ItemMove.perform(request)}
  def perform({:storage, request}), do: {:storage, Zone.Storage.perform(request)}
  def perform({:arrange, request}), do: {:arrange, Zone.Arrange.perform(request)}
  def perform({:drop, request}), do: {:drop, Zone.Drop.perform(request)}
  def perform({:pick_up, request}), do: {:pick_up, Zone.PickUp.perform(request)}
  def perform({:equip, request}), do: {:equip, Zone.Equip.perform(request)}
  def perform({:removal, request}), do: {:removal, Zone.Removal.perform(request)}

  def perform({:inform, p, handle}), do: {:informed, Zone.Presence.inform(p, handle)}
  def perform({:move, p, kind, from, to}), do: {:moved, Zone.Presence.move(p, kind, from, to)}
  def perform({:stop, p, loc}), do: {:moved, Zone.Presence.stop(p, loc)}
  def perform({:action, p, action}), do: {:moved, Zone.Presence.action(p, action)}
  def perform({:chat, p, kind, line}), do: {:chatted, Zone.Presence.chat(p, kind, line)}
  def perform(:server_parameters), do: {:server_parameters, Zone.Chat.common().shout}

  defp line(%{item_link_count: n, content: content, links: links}),
    do: %{item_link_count: n, content: content, links: links}

  defp auto_save_timer,
    do: Process.send_after(self(), {:timer, :auto_save}, Application.get_env(:pinata, :auto_save_ms, 600_000))

  defp save_text(:not_found), do: "character not found"
  defp save_text(:database), do: "database failure"
  defp save_text(:not_on_map), do: "not on the map"
  defp save_text(:map_lost), do: "map instance lost"
  defp save_text(:map_timeout), do: "map instance did not answer"

  # The lines of a leave: removed and saved, or why not.
  defp left({:ok, player}, p), do: [{:log, :info, "left the world: character #{p.character_id}, map #{player.map}"}]

  defp left({:error, {:save, reason}}, p),
    do: [{:log, :error, "save at leave failed: character #{p.character_id}, " <> save_text(reason)}]

  defp left({:error, :map_lost}, p),
    do: [{:log, :error, "save at leave failed: character #{p.character_id}, " <> save_text(:map_lost)}]

  # Not retried: the removal is in the map instance's mailbox, a second call could only find the player gone.
  defp left({:error, :map_timeout}, p),
    do: [{:log, :error, "save at leave failed: character #{p.character_id}, " <> save_text(:map_timeout)}]

  defp left({:error, :not_on_map}, _p), do: []

  defp skipped_lines(%Zone.Presence{character_id: id}, items) do
    %{unknown: unknown, invalid: invalid} = Zone.Items.skipped(items)

    skipped_line(id, unknown, "of unknown items") ++ skipped_line(id, invalid, "with unreadable attributes")
  end

  defp skipped_line(_id, 0, _what), do: []

  defp skipped_line(id, n, what),
    do: [{:log, :warning, "map login: character #{id}: #{n} item instances #{what} not sent"}]

  # The one close for a dead map instance; terminate/1 then has nothing to leave, it writes the game log row
  # world_lost of the presence kept in `lost` (none after a failed entry: Zone.Presence.enter/3 wrote it).
  defp lost(state),
    do:
      {%{state | step: :left, presence: :none, lost: state.presence, menu: :none, npc: :none},
       [{:close, :warning, "map instance lost"}]}

  # The one close for a map instance that is alive but did not answer: the state keeps the presence, so
  # terminate/1 asks once more (Zone.Presence.leave/1) and saves the player if the map instance answers.
  defp timed_out(state), do: {state, [{:close, :warning, "map instance did not answer"}]}

  # The peer metadata set by Net.Connection: "address:port".
  defp address do
    case Logger.metadata()[:peer] do
      peer when is_binary(peer) -> peer |> String.split(":") |> Enum.drop(-1) |> Enum.join(":")
      _none -> ""
    end
  end

  defp code(:no_session), do: 0x141
  defp code(:no_ticket), do: 0x141
  defp code(:wrong_node), do: 0x141
  defp code(:wrong_character), do: 0x590

  defp text(:no_session), do: "no session for the handle"
  defp text(:no_ticket), do: "no map-login ticket"
  defp text(:wrong_node), do: "reserved for another Zone node"
  defp text(:wrong_character), do: "not the reserved character"

  defp entry_text(:not_found), do: "character not found"
  defp entry_text(:database), do: "database failure"
  defp entry_text(:no_map), do: "no map instance"
  defp entry_text(:game_data), do: "a game data row is missing"
  defp entry_text(:no_block_data), do: "block data unreadable"
  defp entry_text(:full), do: "map instance full"
  defp entry_text(:no_free_cell), do: "no free cell"
end
