defmodule Zone.Sight do
  @moduledoc """
  The sight rules of a map instance as pure functions (`docs/technical/sight.md`): who sees whom, the entry
  exchange, the appear and disappear packets of a step, the exchange of a dimension change, the receivers of a
  broadcast and the answer to `0x1C01`.

  An object is in sight of another when `dist² < Sight²` (`MapInfo.Sight`, the radius of the view), both are in the
  same dimension or one of them in -1, and the sub-layer table lets the one be shown to the other (`sees?/2`).
  Nothing here keeps a "seen" list: a step computes appears and disappears from the old and the new position.

  A delivery `{player, packets}` is a list of packets for the connection of one player, in order.

  Ground items (`Zone.GroundItem`) are objects of the view (`items`) and of the grid: they are shown with `0x1C0A`,
  whose pick-up bit is computed for each receiver, at map entry in `0x1C0B` batches behind the players and NPCs; they
  see nothing, do not count for the crowd figure and cause no delivery of their own. P02-B27 is fixed for them too:
  a ground item of another dimension is not in sight.
  """

  alias Persistence.Equipment
  alias Proto.Packets.BriefinfoBriefinfodeleteCmd
  alias Proto.Packets.BriefinfoCharacterCmd
  alias Proto.Packets.BriefinfoItemonfieldCmd
  alias Proto.Packets.BriefinfoLogincharacterCmd
  alias Proto.Packets.BriefinfoMobCmd
  alias Proto.Packets.MapLogoutCmd
  alias Zone.GroundItem
  alias Zone.Grid

  @type object :: Zone.Player.t() | Zone.Npc.t() | GroundItem.t()
  @type view :: %{
          radius: non_neg_integer(),
          grid: Grid.t(),
          npcs: %{non_neg_integer() => Zone.Npc.t()},
          players: %{non_neg_integer() => Zone.Player.t()},
          items: %{non_neg_integer() => GroundItem.t()}
        }
  @type delivery :: {Zone.Player.t(), [struct()]}

  # SendMyBrief of original-data/9Data/Shine/World/SubLayerInteract.txt (sublayerview.sli_Interactive,
  # DAT_0d67a118): row = the sub-layer of the object shown, column = the sub-layer of the receiver; 1 = shown.
  # 0 Base, 1 RangerStealth, 2 Observer, 3 AdminHide, 4 GMDoor, 5 GMPlayer.
  @sub_layers {
    {1, 1, 1, 1, 0, 1},
    {0, 0, 0, 1, 0, 1},
    {0, 0, 0, 1, 1, 1},
    {0, 0, 0, 0, 1, 1},
    {0, 0, 0, 0, 0, 0},
    {1, 0, 0, 0, 1, 1}
  }

  # the crowd figure counts the objects within 500 units; 29 or more shrink the radius (cbd_DistanceSquar @ FUN_0043e740)
  @crowd_range 500
  @crowd_min 29
  @batch 28

  @doc """
  Whether the viewer is shown the other object: the same dimension or one of them in -1, and the sub-layer table.
  One way; each direction is tested on its own. P02-B27 fixed: objects in different dimensions are not in sight.
  """
  @spec sees?(object(), object()) :: boolean()
  def sees?(viewer, shown) do
    same_dimension = viewer.dimension == shown.dimension or viewer.dimension == -1 or shown.dimension == -1
    same_dimension and @sub_layers |> elem(shown.sub_layer) |> elem(viewer.sub_layer) == 1
  end

  @doc """
  The radius of the entry exchange for `n` objects within 500 units of the entrant (`cbd_DistanceSquar` @
  FUN_0043e740): below 29 the map's radius, from 29 on `√(75,000,000 / n)` with `n` at most 528, at most 1600.
  """
  @spec crowd_radius(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def crowd_radius(n, radius) when n < @crowd_min, do: radius
  def crowd_radius(n, _radius), do: min(1600, trunc(:math.sqrt(75_000_000 / min(n, 528))))

  @doc """
  The appear packet `0x1C06` of a player (no move, no abstates, no title, no guild). Its `mode` is 0 before `0x1803`,
  else the stance; it carries the emote state (`Zone.Player`, `docs/technical/flows/actions.md`).
  """
  @spec brief(Zone.Player.t()) :: BriefinfoLogincharacterCmd.t()
  def brief(%Zone.Player{character: c} = p) do
    {emoticon_id, emoticon_frame} = p.emoticon

    %BriefinfoLogincharacterCmd{
      handle: p.handle,
      name: c.name,
      x: p.x,
      y: p.y,
      dir: p.dir,
      mode: if(p.mode == 0, do: 0, else: p.stance),
      chrclass: c.class,
      gender: c.gender,
      shape_class: c.class,
      race: c.race,
      hairtype: c.hair,
      haircolor: c.hair_color,
      faceshape: c.face,
      equip: for(slot <- Equipment.look_slots(), do: Equipment.item_id(p.equipment, slot)),
      upgrade_righthand: Equipment.upgrade(p.equipment, 12),
      upgrade_lefthand: Equipment.upgrade(p.equipment, 10),
      upgrade_leg: Equipment.upgrade(p.equipment, 19),
      upgrade_body: Equipment.upgrade(p.equipment, 7),
      upgrade_unused: 0,
      upgrade_shoes: Equipment.upgrade(p.equipment, 21),
      shapedata_rest: <<0, 0>>,
      polymorph: 0xFFFF,
      emoticon_id: emoticon_id,
      emoticon_frame: emoticon_frame,
      title_type: 0,
      title_element: 0,
      title_mob_id: 0,
      abstatebit: <<0::792>>,
      myguild: 0,
      type: 2,
      is_guild_academy_member: 0,
      is_auto_pick: 0,
      level: c.level,
      animation: "",
      mover_handle: 0xFFFF,
      mover_slot: 0x0A,
      kq_team_type: 2,
      is_use_item_minimon: 0
    }
  end

  @doc """
  The packets that make a player or an NPC appear to a receiver: a player's `0x1C06`, followed by its remembered move
  packet with `from` = its current position (`ResendLastMove` FUN_005555e0); an NPC's appear element. A ground item
  appears with its `0x1C0A` for one viewer (`Zone.GroundItem.brief/2`).
  """
  @spec appear(Zone.Player.t() | Zone.Npc.t()) :: [struct()]
  def appear(%Zone.Player{move: :none} = player), do: [brief(player)]
  def appear(%Zone.Player{move: move} = player), do: [brief(player), %{move | from_x: player.x, from_y: player.y}]
  def appear(%Zone.Npc{brief: brief}), do: [brief]

  # the appear packets of any object for one viewer
  defp appear_to(%GroundItem{} = item, viewer), do: [GroundItem.brief(item, viewer)]
  defp appear_to(object, _viewer), do: appear(object)

  @doc """
  The entry exchange of a player that has just turned to mode 1 (`so_ExchageBriefInfo` @ FUN_00441460): the
  packets for the entrant (`0x1C07` batches of the players in sight, `0x1C09` batches of the NPCs and `0x1C0B`
  batches of the ground items, at most 28 each: a full batch goes out during the walk, then the rest of the players,
  then the rest of the NPCs, then the rest of the ground items) and one delivery of its appear packet to every player
  that sees it. Players and ground items count at the crowd-shrunk radius with `dist² <= r²`; NPCs count without a
  distance limit (capture `idle_in_world`). Ground items do not count for the crowd figure. The pick-up bit of each
  ground item is computed for the entrant (Z18-B16 fixed).
  """
  @spec entry(view(), Zone.Player.t()) :: {[struct()], [delivery()]}
  def entry(view, %Zone.Player{handle: handle} = entrant) do
    pos = {entrant.x, entrant.y}

    r =
      view.grid
      |> Grid.query(pos, @crowd_range, handle)
      |> Enum.count(&(not Map.has_key?(view.items, &1)))
      |> crowd_radius(view.radius)

    near =
      for h <- Grid.query(view.grid, pos, r + 1, handle),
          o <- near(view, h),
          dist2(o, pos) <= r * r,
          do: {h, {o.x, o.y}}

    npcs = for {h, npc} <- view.npcs, do: {h, {npc.x, npc.y}}

    {out, batches, deliveries} =
      near
      |> Kernel.++(npcs)
      |> Grid.walk_order(pos, handle)
      |> Enum.reduce({[], %{chars: [], mobs: [], items: []}, []}, fn h, acc -> exchange(view, entrant, h, acc) end)

    out = out |> flush(:chars, batches.chars) |> flush(:mobs, batches.mobs) |> flush(:items, batches.items)
    {Enum.reverse(out), Enum.reverse(deliveries)}
  end

  # the players in mode 1 and the ground items of a handle, as a list of zero or one
  defp near(view, h) do
    case view do
      %{players: %{^h => %Zone.Player{mode: 1} = p}} -> [p]
      %{items: %{^h => %GroundItem{} = item}} -> [item]
      %{} -> []
    end
  end

  defp exchange(view, entrant, h, {out, batches, deliveries}) do
    case view do
      %{npcs: %{^h => npc}} ->
        {out, batches} = if sees?(entrant, npc), do: add(out, batches, :mobs, npc.brief), else: {out, batches}
        {out, batches, deliveries}

      %{players: %{^h => other}} ->
        deliveries = if sees?(other, entrant), do: [{other, appear(entrant)} | deliveries], else: deliveries
        {out, batches} = if sees?(entrant, other), do: add(out, batches, :chars, brief(other)), else: {out, batches}
        {out, batches, deliveries}

      %{items: %{^h => item}} ->
        {out, batches} =
          if sees?(entrant, item), do: add(out, batches, :items, GroundItem.brief(item, entrant)), else: {out, batches}

        {out, batches, deliveries}
    end
  end

  # a batch that holds 28 goes out before the 29th is added (bixc_Exchange @ FUN_0043fd00, bixm_Exchange @ FUN_0043fe40)
  defp add(out, batches, kind, element) do
    case Map.fetch!(batches, kind) do
      batch when length(batch) == @batch -> {flush(out, kind, batch), Map.put(batches, kind, [element])}
      batch -> {out, Map.put(batches, kind, [element | batch])}
    end
  end

  defp flush(out, _kind, []), do: out
  defp flush(out, :chars, batch), do: [%BriefinfoCharacterCmd{chars: Enum.reverse(batch)} | out]
  defp flush(out, :mobs, batch), do: [%BriefinfoMobCmd{mobs: Enum.reverse(batch)} | out]
  defp flush(out, :items, batch), do: [%BriefinfoItemonfieldCmd{items: Enum.reverse(batch)} | out]

  @doc """
  The deliveries of one step of a player from its position in `player` to `new`: first the appears of the objects
  that come into sight (both ways; an NPC and a ground item only to the mover), then the `0x1C0E` of the players
  that leave it (both ways) and of the ground items that leave it (to the mover; NPCs are never removed). The
  mover's own appear carries its position before the step (capture 45: the original sends it before it sets the
  position). A player in mode 0 causes nothing.
  """
  @spec step(view(), Zone.Player.t(), Grid.point()) :: [delivery()]
  def step(_view, %Zone.Player{mode: 0}, _new), do: []

  def step(view, %Zone.Player{handle: handle} = mover, new) do
    old = {mover.x, mover.y}
    r2 = view.radius * view.radius

    appears =
      for h <- Grid.query(view.grid, new, view.radius, handle),
          o <- shown(view, h),
          dist2(o, old) >= r2,
          d <- appear_both(mover, o),
          do: d

    disappears =
      for h <- Grid.query(view.grid, old, view.radius, handle),
          o <- near(view, h),
          dist2(o, new) >= r2,
          d <- disappear_both(mover, o),
          do: d

    appears ++ disappears
  end

  defp appear_both(mover, %Zone.Player{} = o) do
    if(sees?(o, mover), do: [{o, appear(mover)}], else: []) ++
      if sees?(mover, o), do: [{mover, appear(o)}], else: []
  end

  defp appear_both(mover, %Zone.Npc{} = o), do: if(sees?(mover, o), do: [{mover, appear(o)}], else: [])
  defp appear_both(mover, %GroundItem{} = o), do: if(sees?(mover, o), do: [{mover, appear_to(o, mover)}], else: [])

  defp disappear_both(mover, %GroundItem{} = o),
    do: if(sees?(mover, o), do: [{mover, [%BriefinfoBriefinfodeleteCmd{handle: o.handle}]}], else: [])

  defp disappear_both(mover, %Zone.Player{} = o) do
    if(sees?(o, mover), do: [{o, [%BriefinfoBriefinfodeleteCmd{handle: mover.handle}]}], else: []) ++
      if sees?(mover, o), do: [{mover, [%BriefinfoBriefinfodeleteCmd{handle: o.handle}]}], else: []
  end

  @doc """
  The deliveries of a dimension change of a player in mode 1 (`&dimension`), computed once from its sight under the
  old number (`old.dimension`) and under `n`. In this order: `0x1805` to the players that saw it under the old
  number (also when `n` is the same); to the player itself the `0x1C0E` of every object it no longer sees, then the
  appear packets of every object it sees only now; its own appear to the players that see it under `n`. Players
  count in mode 1 within the full radius, NPCs without a distance limit, as in `entry/2`. Ground items within the
  full radius join the player's own delivery: the `0x1805` of each one it no longer sees after the `0x1C0E` of the
  players and NPCs, the `0x1C0A` (with its own pick-up bit) of each one it sees only now after the other appears
  (P02-B27 fixed for ground items). An object whose sight does not change gets nothing more. A player in mode 0
  causes nothing.
  """
  @spec dimension(view(), Zone.Player.t(), integer()) :: [delivery()]
  def dimension(_view, %Zone.Player{mode: 0}, _n), do: []

  def dimension(view, %Zone.Player{handle: handle} = old, n) do
    new = %{old | dimension: n}

    near = for h <- Grid.query(view.grid, {old.x, old.y}, view.radius, handle), o <- near(view, h), do: o
    players = for %Zone.Player{} = o <- near, do: o
    items = for %GroundItem{} = o <- near, do: o

    npcs = for {_h, %Zone.Npc{brief: %{}} = npc} <- Enum.sort(view.npcs), do: npc
    gone = for o <- players, sees?(o, old), do: {o, [%MapLogoutCmd{handle: handle}]}
    shown = for o <- players, sees?(o, new), do: {o, appear(new)}
    gone ++ own_view(old, new, players ++ npcs, items) ++ shown
  end

  # the player's own delivery of a dimension change: deletes of what it no longer sees, then appears of what is new;
  # ground items leave with 0x1805 after the deletes and appear after the other appears
  defp own_view(old, new, objects, items) do
    lost = &(sees?(old, &1) and not sees?(new, &1))
    found = &(sees?(new, &1) and not sees?(old, &1))
    deletes = for o <- Enum.filter(objects, lost), do: %BriefinfoBriefinfodeleteCmd{handle: o.handle}
    items_gone = for o <- Enum.filter(items, lost), do: %MapLogoutCmd{handle: o.handle}
    appears = for o <- Enum.filter(objects, found), packet <- appear(o), do: packet
    items_shown = for o <- Enum.filter(items, found), packet <- appear_to(o, new), do: packet

    case deletes ++ items_gone ++ appears ++ items_shown do
      [] -> []
      packets -> [{new, packets}]
    end
  end

  @doc """
  The players that see a ground item: mode 1, in sight at the full radius (`dist² < Sight²`) and shown the item, in
  grid order. They receive its `0x1C0A`, its re-broadcast and its `0x1805`.
  """
  @spec viewers(view(), GroundItem.t()) :: [Zone.Player.t()]
  def viewers(view, %GroundItem{} = item) do
    for h <- Grid.query(view.grid, {item.x, item.y}, view.radius, item.handle),
        %Zone.Player{mode: 1} = o <- [Map.get(view.players, h)],
        sees?(o, item),
        do: o
  end

  @doc "The players that receive what the sender does: mode 1, in sight at the full radius and shown the sender."
  @spec receivers(view(), Zone.Player.t()) :: [Zone.Player.t()]
  def receivers(_view, %Zone.Player{mode: 0}), do: []

  def receivers(view, %Zone.Player{handle: handle} = sender) do
    for h <- Grid.query(view.grid, {sender.x, sender.y}, view.radius, handle),
        %Zone.Player{mode: 1} = o <- [Map.get(view.players, h)],
        sees?(o, sender),
        do: o
  end

  @doc """
  The answer to `0x1C01`: the appear packets of the object (a player, an NPC or a ground item, whose `0x1C0A` carries
  the requester's pick-up bit) when the requester (mode 1) sees it and it is in sight (`dist² < Sight²`), else
  nothing. The in-sight check is the fix decided in issue 90; Z02-B3 is not reachable without abstates.
  """
  @spec inform(view(), Zone.Player.t(), non_neg_integer()) :: [struct()]
  def inform(_view, %Zone.Player{mode: 0}, _handle), do: []
  def inform(_view, %Zone.Player{handle: handle}, handle), do: []

  def inform(view, %Zone.Player{} = requester, handle) do
    case shown(view, handle) do
      [target] ->
        if dist2(target, {requester.x, requester.y}) < view.radius * view.radius and sees?(requester, target),
          do: appear_to(target, requester),
          else: []

      [] ->
        []
    end
  end

  # the object of a handle as a list of zero or one, when it is shown: a player in mode 1, an NPC with a MobInfo row
  # or a ground item
  defp shown(view, h) do
    case view do
      %{players: %{^h => %Zone.Player{mode: 1} = p}} -> [p]
      %{npcs: %{^h => %Zone.Npc{brief: %{}} = npc}} -> [npc]
      %{items: %{^h => %GroundItem{} = item}} -> [item]
      %{} -> []
    end
  end

  defp dist2(%{x: x, y: y}, {px, py}), do: (x - px) * (x - px) + (y - py) * (y - py)
end
