defmodule Zone.Link do
  @moduledoc """
  The map change of a Zone connection (flow: `docs/technical/flows/map-change.md`): the destination of a Gate NPC
  (`LinkTable`) or of a town portal (`TownPortal.shn`), the confirmation menu `0x3C01` of a gate, and `run/4`, the
  steps of the change itself.

  `run/4` takes the connection's `Zone.Presence` and the live player the caller just fetched. It asks WorldManager for
  the Zone node of the target map (`Cluster.WorldManager.zone_of/2`), saves the player (kind `{:map_change, minutes}`:
  the play minutes and the logout time, no game log row) and removes it from the map instance
  (`Zone.Presence.depart/2`) and parks it in the session as the reservation (`Cluster.Reservation`,
  `Cluster.Sessions.reserve/2`); the answer is `0x180A` with the node's address and the session handle. A target on
  the player's own map instance saves and moves the player inside the instance (`Zone.Presence.relocate/3`) and
  answers `0x1809`. A target on another map instance of this node whose `FieldList` machine number is the one of the
  player's map (the original's "same zone", Z01 §7.1) saves (`:auto`), enters the player into the target instance
  under its handle, removes it from the old one (`0x1805` to the players in sight) (`Zone.Presence.hand_over/4`) and
  answers `0x1809` on the same connection; a handle in use on the target, or any other failure before the save, falls
  back to the reconnect. The first failing step is the result and nothing after it runs. The map instance places the
  arriving player on a free cell (`Zone.Placement`); `0x1809` carries the placed point, and no free cell refuses the
  change with `:no_free_cell`. A map instance that is found dead is `{:error, :map_lost}`, one that does not answer
  in 5 s `{:error, :map_timeout}`. A target instance that does not answer the enter of `hand_over/4` in time is sent
  `Zone.MapInstance.discard/3` and the change falls back to the reconnect. A removal that the map instance does not
  answer in 5 s (`depart/2`, or the old instance in `hand_over/4`) is `{:error, {:removal_timeout, outcome}}`
  (`t:Zone.Presence.removal_timeout/0`): the connection saved the leave itself.

  `Zone.Link` is the map change flow module of the Zone connection (`Zone.Flow`, rule:
  `docs/technical/flow-modules.md`). `Zone.Handler` dispatches to it and holds nothing of the flow; the flow changes
  the state fields `step`, `presence` and `menu`, and clears `npc` (the open NPC of `Zone.NpcMenu`, with the account
  storage of the item state: `Zone.NpcMenu.closed/1`) and `buy_back` (the buy-back list of `Zone.BuyBack`) on every
  map change. `packet/2` checks the packet in the step the handler let through, `perform/1` runs the request in the
  connection process (`t:request/0`), `result/2` turns its `t:result/0` into the answer packets and the log line;
  `{:error, :map_lost}` and `{:error, :map_timeout}` are answered by the handler (`map instance lost`, `map instance
  did not answer`), and so is `{:error, {:removal_timeout, outcome}}` (the leave line of the connection's own leave,
  then `map instance did not answer`).

  In the world, `0x200A` on a Gate NPC within 1000 units (checked by `Zone.NpcMenu`, which hands the click over to
  `click/3`) opens the menu `0x3C01` with the `LinkTable` destination; the answer `0x3C02 {0}` within 1000 units of where the menu opened runs the change, any other answer closes the menu.
  `0x181A` near a town portal NPC (`Gate_Town`) runs the change to the `TownPortal.shn` row and answers `0x181B`
  (`0x19C1` before `0x180A`, or the refusal code); in step `:loading` it answers `0x19C2`. The change to another map
  instance saves the player, removes it from the map, parks it in the session and sends `0x180A`; the connection
  stays open in step `:left` until the client closes it. A change inside the map instance sends `0x1809` and returns
  to step `:loading`; the next `0x1803` runs the burst again (one auto-save timer per connection). A change to
  another map instance of this node with the same `FieldList` machine number also sends `0x1809` on the same
  connection, the handle kept. The new connection redeems the reservation as a `Cluster.Reservation.Entry` of kind
  `:map_change`: no database load, the parked player arrives on the reserved map and position
  (`Zone.Player.arrive/4`).

  The GM command `&linkto` (flow: `docs/technical/flows/gm-commands.md`) is parsed by `Zone.GmCommand`, which returns
  the effect of `linkto/3`: the change to a free spot of the own map (no argument), the `RegenX` / `RegenY` point of
  `MapInfo` (`<map>`) or a point (`<map> <x> <y>`); an unknown map, a map that is not running and `&linkto -` answer
  `0x2011` "Invalid map name".

  The refusals (origin × reason → answer, level, line), the line before the answer:

  | Reason | Gate | Town portal | `&linkto` | Level |
  |---|---|---|---|---|
  | `:too_far` | nothing | – | – | `debug` |
  | `:not_running` | nothing | `0x19C2` | "Invalid map name", no line | `info` |
  | `:no_map_info` | nothing | `0x19C2` | "Invalid map name", no line | `info` |
  | `{:save, _}` | nothing | `0x19C2` | nothing | `error` |
  | `:not_on_map`, `:no_free_cell` | nothing | `0x19C2` | nothing | `warning` |
  | `:no_session` | close `map change failed: no session` | the same | the same | `warning` |

  A town portal far from `Gate_Town`, with an invalid index or for too low a level answers `0x19C2`, `0x19C3`,
  `0x19C4` without a line.
  """

  @behaviour Zone.Flow

  alias Proto.Packets.ActNoticeCmd
  alias Proto.Packets.MapLinkotherCmd
  alias Proto.Packets.MapLinksameCmd
  alias Proto.Packets.MapTownportalAck
  alias Proto.Packets.MapTownportalReq
  alias Proto.Packets.MenuServermenuAck
  alias Proto.Packets.MenuServermenuReq
  alias Proto.Packets.ServerMenu

  @type dest :: %{map: binary(), map_client: binary(), x: non_neg_integer(), y: non_neg_integer()}
  @type refusal ::
          :no_map_info
          | :not_running
          | :not_on_map
          | :no_free_cell
          | {:save, :not_found | :database}
          | :no_session
          | :map_lost
          | :map_timeout
          | Zone.Presence.removal_timeout()
  @type menu :: {dest(), opened_at :: Zone.Grid.point(), gate :: binary()}
  @type origin :: {:gate, gate :: binary(), opened_at :: Zone.Grid.point()} | :town_portal | :gm
  @type from :: %{character_id: pos_integer(), map: binary() | :none}
  @type outcome ::
          {:other, MapLinkotherCmd.t()}
          | {:same, MapLinksameCmd.t()}
          | {:moved, Zone.Presence.t(), MapLinksameCmd.t()}
          | {:error,
             :too_far
             | :no_map_info
             | :not_running
             | :not_on_map
             | :no_free_cell
             | {:save, :not_found | :database}
             | :no_session}
  @type request ::
          {:gate, Zone.Presence.t(), session :: pid(), menu()}
          | {:town_portal, Zone.Presence.t(), session :: pid(), index :: non_neg_integer()}
          | {:linkto, Zone.Presence.t(), session :: pid(), args :: [binary()]}
  @type result ::
          {:error, Zone.Presence.unanswered() | Zone.Presence.removal_timeout()}
          | {:log, :info, String.t()}
          | {:refused, 0x19C2 | 0x19C3 | 0x19C4}
          | {:notice, String.t()}
          | {:linked, origin(), from(), dest() | :none, outcome()}

  # the answer to a gate menu counts within 1000 units of where it opened: dist² ≤ 1 000 000 (Z02 §6.6)
  @menu_reach2 1_000_000

  @doc "The check of a map change packet in the step the handler's dispatch let through."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, menu: {_dest, _origin, _name} = menu} = state,
        %MenuServermenuAck{reply: 0}
      ),
      do: {%{state | menu: :none}, [ask({:gate, p, state.session, menu})]}

  def packet(%Zone.Handler{step: :in_world} = state, %MenuServermenuAck{}), do: {%{state | menu: :none}, []}

  def packet(%Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p} = state, %MapTownportalReq{index: i}),
    do: {state, [ask({:town_portal, p, state.session, i})]}

  def packet(%Zone.Handler{step: :loading} = state, %MapTownportalReq{}),
    do: {state, [{:send, %MapTownportalAck{error: 0x19C2}}]}

  @doc "The effect that runs `&linkto` with its arguments (`Zone.GmCommand` returns it)."
  @spec linkto([binary()], Zone.Presence.t(), pid()) :: Net.Handler.effect()
  def linkto(args, %Zone.Presence{} = p, session), do: ask({:linkto, p, session, args})

  defp ask(request), do: {:perform, {:map_change, request}}

  @doc "Runs a map change request in the connection process."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:gate, %Zone.Presence{} = p, session, {dest, origin, name}}) do
    how = {:gate, name, origin}

    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{x: x, y: y} = live} ->
        if dist2({x, y}, origin) <= @menu_reach2,
          do: linked(how, from(p, live.map), dest, run(p, live, session, dest)),
          else: linked(how, from(p, live.map), dest, {:error, :too_far})

      {:error, reason} ->
        linked(how, from(p, :none), dest, {:error, reason})
    end
  end

  # not in the original: it accepts 0x181A anywhere, a free teleport for a modified client.
  # The level is the live one.
  def perform({:town_portal, %Zone.Presence{} = p, session, i}) do
    with {:ok, true} <- Zone.Presence.near_npc(p, "Gate_Town"),
         {:ok, live} <- Zone.Presence.current(p),
         {:ok, dest} <- town_portal(i, live.character.level) do
      linked(:town_portal, from(p, live.map), dest, run(p, live, session, dest))
    else
      {:ok, false} -> {:refused, 0x19C2}
      {:error, :not_on_map} -> {:refused, 0x19C2}
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
      {:error, code} when is_integer(code) -> {:refused, code}
    end
  end

  def perform({:linkto, %Zone.Presence{} = p, session, []}) do
    with {:ok, {x, y}} <- Zone.Presence.free_spot(p),
         {:ok, live} <- Zone.Presence.current(p) do
      dest = %{map: live.map, map_client: live.map, x: x, y: y}
      linked(:gm, from(p, live.map), dest, run(p, live, session, dest))
    else
      {:error, :no_free_spot} -> {:log, :info, "&linkto ignored: no free spot found"}
      {:error, :not_on_map} -> linked(:gm, from(p, :none), :none, {:error, :not_on_map})
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  # shortcut: &linkto - (back to the normal location) is not built (issue 93)
  def perform({:linkto, %Zone.Presence{}, _session, ["-" <> _ | _]}), do: {:notice, "Invalid map name"}

  def perform({:linkto, %Zone.Presence{} = p, session, [name | rest]}) do
    with {:ok, info} <- GameData.fetch(GameData.MapInfo, name),
         {x, y} when x >= 0 and y >= 0 <- linkto_point(rest, info) do
      link(:gm, p, session, %{map: name, map_client: name, x: x, y: y})
    else
      :error -> {:notice, "Invalid map name"}
      {_x, _y} -> {:log, :info, "&linkto ignored: coordinates out of range"}
    end
  end

  @doc """
  The answer to the result of a map change request (never `{:error, :map_lost}`, `{:error, :map_timeout}` or
  `{:error, {:removal_timeout, _}}`: the handler answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:log, level, text}), do: {state, [{:log, level, text}]}
  def result(state, {:refused, code}), do: {state, [{:send, %MapTownportalAck{error: code}}]}
  def result(state, {:notice, text}), do: {state, [{:send, %ActNoticeCmd{unused: 0, text: text}}]}

  # The line comes before the answers, as the WorldManager refusals do: a reader of the answers finds it written.
  def result(state, {:linked, origin, from, dest, {:other, cmd}}),
    do:
      {Zone.NpcMenu.closed(%{state | step: :left, presence: :none, menu: :none}),
       [map_change_line(from, dest) | ack(origin)] ++ [{:send, cmd}]}

  def result(state, {:linked, origin, _from, _dest, {:same, cmd}}),
    do:
      {Zone.NpcMenu.closed(%{state | step: :loading, menu: :none, buy_back: Zone.BuyBack.new()}),
       ack(origin) ++ [{:send, cmd}]}

  # One connection, one auto-save timer: the next 0x1803 arms it again.
  def result(state, {:linked, origin, from, dest, {:moved, presence, cmd}}),
    do:
      {Zone.NpcMenu.closed(%{state | step: :loading, presence: presence, menu: :none, buy_back: Zone.BuyBack.new()}),
       [map_change_line(from, dest) | ack(origin)] ++ [{:send, cmd}]}

  # The player is saved and removed already; nothing to answer.
  def result(state, {:linked, _origin, _from, _dest, {:error, :no_session}}),
    do:
      {Zone.NpcMenu.closed(%{state | step: :left, presence: :none, menu: :none}),
       [{:close, :warning, "map change failed: no session"}]}

  def result(state, {:linked, _origin, _from, _dest, {:error, :too_far}}),
    do: {state, [{:log, :debug, "server menu answer dropped: too far from where the menu opened"}]}

  def result(state, {:linked, :gm, _from, _dest, {:error, reason}}) when reason in [:not_running, :no_map_info],
    do: {state, [{:send, %ActNoticeCmd{unused: 0, text: "Invalid map name"}}]}

  # The line comes before the answer, as the WorldManager refusals do.
  def result(state, {:linked, origin, from, dest, {:error, reason}}),
    do: {state, [{:log, level(reason), refusal_text(origin, from, dest, reason)} | refuse(origin)]}

  @doc "The click on a Gate NPC, handed over by `Zone.NpcMenu`: the menu `0x3C01` and the `menu` field, or the line."
  @spec click(Zone.Handler.t(), Zone.Npc.t(), Zone.Grid.point()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def click(state, %Zone.Npc{row: %{map: map}} = npc, point) do
    case gate(npc) do
      # Zone.NpcMenu hands over Gate rows only
      {:error, :no_role} ->
        {state, []}

      {:error, :no_link} ->
        {state, [{:log, :info, "gate #{npc.row.mob_name} on map #{map}: no LinkTable row for #{npc.row.role_arg}"}]}

      {:ok, dest} ->
        case menu(dest, npc.handle, point) do
          {:ok, packet} ->
            {%{state | menu: {dest, point, npc.row.mob_name}}, [{:send, packet}]}

          {:error, :no_map_info} ->
            {state, [{:log, :info, "gate #{npc.row.mob_name} on map #{map}: no MapInfo row for #{dest.map_client}"}]}
        end
    end
  end

  @doc "The destination of a Gate NPC: the first `LinkTable` row of its argument with a valid position."
  @spec gate(Zone.Npc.t()) :: {:ok, dest()} | {:error, :no_role | :no_link}
  def gate(%Zone.Npc{row: %{role: "Gate", role_arg: arg}}) do
    case Enum.find(GameData.lookup(GameData.LinkTable, :argument, arg), &(&1.x >= 0 and &1.y >= 0)) do
      nil -> {:error, :no_link}
      link -> {:ok, %{map: link.map_server, map_client: link.map_client, x: link.x, y: link.y}}
    end
  end

  def gate(%Zone.Npc{}), do: {:error, :no_role}

  @doc "The destination of a town portal row for a player of the level: `0x19C3` invalid index, `0x19C4` level too low."
  @spec town_portal(non_neg_integer(), pos_integer()) :: {:ok, dest()} | {:error, 0x19C3 | 0x19C4}
  def town_portal(index, level) do
    case GameData.fetch(GameData.TownPortal, index) do
      {:ok, %{x: x, y: y} = row} when x >= 0 and y >= 0 ->
        if level < row.min_level,
          do: {:error, 0x19C4},
          else: {:ok, %{map: row.map_name, map_client: row.map_name, x: x, y: y}}

      _none ->
        {:error, 0x19C3}
    end
  end

  @doc "The confirmation menu of a gate (Z02 §6.6): the shown name of the client map, \"Yes\" (0) and \"No\" (1)."
  @spec menu(dest(), 0..0xFFFF, Zone.Grid.point()) :: {:ok, MenuServermenuReq.t()} | {:error, :no_map_info}
  def menu(dest, npc_handle, {x, y}) do
    case GameData.fetch(GameData.MapInfo, dest.map_client) do
      {:ok, %{name: name}} ->
        # shortcut: the texts of Script/MenuString.txt (LinkTitle) and Script/ETC.txt (Yes) are constants,
        # read them from the data directory when server menus get their milestone
        {:ok,
         %MenuServermenuReq{
           title: "Do you want to move to " <> name <> " field?",
           priority: 0,
           npc_handle: npc_handle,
           x: x,
           y: y,
           limit_range: 1000,
           menus: [%ServerMenu{reply: 0, string: "Yes"}, %ServerMenu{reply: 1, string: "No"}]
         }}

      :error ->
        {:error, :no_map_info}
    end
  end

  @doc """
  The map change of the connection's player to `dest`: `presence` is the connection's `Zone.Presence`, `current` the
  live player the caller just fetched, `session` the WorldManager session process.
  """
  @spec run(Zone.Presence.t(), Zone.Player.t(), pid(), dest()) ::
          {:other, MapLinkotherCmd.t()}
          | {:same, MapLinksameCmd.t()}
          | {:moved, Zone.Presence.t(), MapLinksameCmd.t()}
          | {:error, refusal()}
  def run(%Zone.Presence{} = presence, %Zone.Player{} = current, session, dest) do
    with {:ok, info} <- tagged(GameData.fetch(GameData.MapInfo, dest.map_client), :no_map_info) do
      if dest.map == current.map,
        do: same(presence, current, info.id, dest),
        else: other(presence, current, session, info.id, dest)
    end
  end

  defp same(presence, current, map_index, dest) do
    with {:ok, moved} <- Zone.Presence.relocate(presence, current, {dest.x, dest.y}) do
      {:same, %MapLinksameCmd{map_index: map_index, x: moved.x, y: moved.y}}
    end
  end

  defp other(presence, current, session, map_index, dest) do
    with {:ok, zone} <- tagged(Cluster.WorldManager.zone_of(current.world_no, dest.map), :not_running),
         :reconnect <- local(presence, current, zone, map_index, dest),
         {:ok, parked} <- Zone.Presence.depart(presence, current),
         reservation =
           Cluster.Reservation.map_change(
             current.character.id,
             current.character.name,
             dest.map,
             {dest.x, dest.y},
             zone.node,
             parked
           ),
         {:ok, handle} <- reserved(presence, Cluster.Sessions.reserve(session, reservation)) do
      {:other,
       %MapLinkotherCmd{
         map_index: map_index,
         x: dest.x,
         y: dest.y,
         zone_ip: zone.host,
         zone_port: zone.port,
         wm_handle: handle
       }}
    end
  end

  defp reserved(_presence, {:ok, handle}), do: {:ok, handle}

  # the player is saved and off the map, and no ticket exists: the stay ends here
  defp reserved(presence, {:error, :no_session} = refused) do
    :ok = Zone.Presence.lost(presence, :no_session)
    refused
  end

  # As the original (Z01 §7.1), no reconnect inside one zone: here the same FieldList machine number and both map
  # instances on this node. Handles are per map instance, so a handle in use on the target falls back to the reconnect.
  defp local(presence, current, zone, map_index, dest) do
    if zone.node == node() and same_machine?(current.map, dest.map) do
      case Zone.Presence.hand_over(presence, current, dest.map, {dest.x, dest.y}) do
        {:ok, moved, entered} -> {:moved, moved, %MapLinksameCmd{map_index: map_index, x: entered.x, y: entered.y}}
        {:error, :unavailable} -> :reconnect
        {:error, _reason} = refused -> refused
      end
    else
      :reconnect
    end
  end

  defp same_machine?(from, to) do
    case {GameData.lookup(GameData.FieldList, :map_id_client, from),
          GameData.lookup(GameData.FieldList, :map_id_client, to)} do
      {[%{machine: m} | _], [%{machine: m} | _]} -> true
      _other -> false
    end
  end

  defp tagged({:ok, value}, _reason), do: {:ok, value}
  defp tagged(:error, reason), do: {:error, reason}

  # the one result every flow shares: the handler closes the connection
  defp linked(_origin, _from, _dest, {:error, :map_lost} = lost), do: lost
  defp linked(_origin, _from, _dest, {:error, :map_timeout} = timeout), do: timeout
  defp linked(_origin, _from, _dest, {:error, {:removal_timeout, _outcome}} = gone), do: gone
  defp linked(origin, from, dest, outcome), do: {:linked, origin, from, dest, outcome}

  # the live player first: its map and position are read at the moment of use
  defp link(how, p, session, dest) do
    case Zone.Presence.current(p) do
      {:ok, live} -> linked(how, from(p, live.map), dest, run(p, live, session, dest))
      {:error, reason} -> linked(how, from(p, :none), dest, {:error, reason})
    end
  end

  defp from(p, map), do: %{character_id: p.character_id, map: map}

  # exactly two numbers name the point; any other count takes the regen point of the map
  defp linkto_point([xs, ys], _info), do: {Zone.GmCommand.number(xs), Zone.GmCommand.number(ys)}
  defp linkto_point(_rest, info), do: {info.regen_x, info.regen_y}

  defp map_change_line(from, dest),
    do: {:log, :info, "map change: character #{from.character_id}, map #{from.map} to #{dest.map}"}

  defp ack(:town_portal), do: [{:send, %MapTownportalAck{error: 0x19C1}}]
  defp ack({:gate, _name, _origin}), do: []
  defp ack(:gm), do: []

  defp refuse(:town_portal), do: [{:send, %MapTownportalAck{error: 0x19C2}}]
  defp refuse({:gate, _name, _origin}), do: []
  defp refuse(:gm), do: []

  defp level(:not_running), do: :info
  defp level(:no_map_info), do: :info
  defp level({:save, _reason}), do: :error
  defp level(:not_on_map), do: :warning
  defp level(:no_free_cell), do: :warning

  defp refusal_text({:gate, name, _origin}, from, dest, :not_running),
    do: "gate #{name} on map #{from.map}: destination #{dest.map} is not running"

  defp refusal_text(:town_portal, _p, dest, :not_running), do: "town portal refused: map #{dest.map} is not running"
  defp refusal_text(_origin, _p, dest, :no_map_info), do: "map change refused: no MapInfo row for #{dest.map_client}"

  defp refusal_text(_origin, from, _dest, {:save, reason}),
    do: "map change refused: save failed: character #{from.character_id}, " <> save_text(reason)

  defp refusal_text(_origin, _p, _dest, :not_on_map), do: "map change failed: not on the map"

  defp refusal_text(_origin, _p, dest, :no_free_cell),
    do: "map change refused: no free cell on #{dest.map} around (#{dest.x}, #{dest.y})"

  defp dist2({ax, ay}, {bx, by}), do: (ax - bx) * (ax - bx) + (ay - by) * (ay - by)

  # the texts of the save lines of Zone.Handler
  defp save_text(:not_found), do: "character not found"
  defp save_text(:database), do: "database failure"
end
