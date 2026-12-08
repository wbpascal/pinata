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
  change with `:no_free_cell`. A map instance that is found dead is `{:error, :map_lost}`.

  The GM command `&linkto` (flow: `docs/technical/flows/gm-commands.md`) enters through the same path:
  `Zone.Handler.perform/1` with `{:gm_linkto, args, presence, session}`.
  """

  alias Proto.Packets.MapLinkotherCmd
  alias Proto.Packets.MapLinksameCmd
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
         {:ok, handle} <- Cluster.Sessions.reserve(session, reservation) do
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
end
