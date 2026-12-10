defmodule Zone.Drop do
  @moduledoc """
  Drop and destroy of an item of the Zone connection (flow: `docs/technical/flows/ground-items.md`): the request
  `0x3007`, the confirmation server menu `0x3C01` with its answer `0x3C02`, the answer `0x3008`, and for a destroy
  `0x3024` / `0x3025` (Z04 §3.1, `capture-validation.md` §30.4, §31.3 to §31.5).

  `Zone.Drop` is a flow module (`Zone.Flow`, tag `:drop`, rule: `docs/technical/flow-modules.md`), the first item
  flow. It owns the state field `items` (the cell of a dropped or destroyed instance is emptied after the
  `Persistence` call) and shares the field `menu` with `Zone.Link`: one server menu per connection, as the original's
  `ServerMenuActor`. An item menu is `{:item, kind, instance, opened_at}`; a gate menu stays the 3-tuple of
  `Zone.Link`. A gate click while an item menu is open replaces it and sends nothing more.

  The checks of `0x3007` in the original's order, with their `0x3008` codes:

  | # | Check | Code |
  |---|---|---|
  | 1 | no `FieldList` row of the player's map, or `CanItem` 0 | `0x30E` |
  | 2 | box 3, 13, 14, 16 (mini-house boxes; only on a KQ map, none runs) | `0x30E` |
  | 2 | any box other than 8 and 9 | `0x303` |
  | 3 | the cell is empty, or holds an unknown or unreadable instance | `0x303` |
  | 4 | not droppable (`BelongTypeInfo.NoDrop`, the belong rule of `Zone.Items.belong/1`): outside the inventory, or not deletable, or a dangling `bt_inx` | `0x30D` |
  | 4 | not droppable but deletable, in the inventory: a server menu is open | `0x13C1` |
  | 4 | not droppable but deletable, in the inventory | first destroy menu, `0x301` |
  | 5 | droppable and the cell's lot is above the request's (whole stacks only; a larger request is accepted) | `0x303` |
  | 6 | droppable: a server menu is open | `0x13C1` |
  | 6 | droppable | drop menu, `0x301` |

  The map check comes first, so `packet/2` computes the verdict of checks 2 to 5 from the item state and `perform/1`
  runs the map check before it. A droppable worn item (box 8) is refused with `0x302` and a `debug` line: the unequip
  that the original runs with the drop is not built (the equipment flow `Zone.Equip` exists, but a drop of a worn item
  stays refused). The request's `x` / `y` are never
  read: the map instance picks the spot. Z04-B3 fixed: every refusal of this flow is a `0x3008`.

  The menus (titles of the original's `ScrString`): drop "Do you want to discard the item?"; destroy, first "If you
  discard this item, it will automatically be destroyed.", second "Do you want to destory the selected item?" (this
  spelling). Each has `npc_handle` `0xFFFF`, the player's position, `limit_range` 1000 and the entries OK (reply 0)
  and Cancel (reply 1).

  The answer `0x3C02`:

  - Any reply other than 0 is Cancel: `0x3025 {0x1829}` (C01-B12 kept: the original answers every Cancel of an item
    menu with this error).
  - An OK whose cell no longer holds exactly the instance the menu was opened for (there is no cell lock between
    menu and OK), from a player farther than 1000 units from where the menu opened, or from a player no longer on the
    map is answered like Cancel with a `debug` line. `0x3C0F` is not sent.
  - The OK of the drop menu deletes the instance with a game log row `item_dropped` (`Persistence.drop_item/3`), then
    the map instance creates the ground item (`Zone.Presence.drop/3`): `0x3001` (the cell empty), the dropper's
    `0x1C0A`, `0x3008 {0x301}`. A refusal of the map instance (`:pool_full` → `0x304` with a `warning` line,
    `:no_spot` and `:not_on_map` → `0x305` with a `debug` line) puts the row back under the same key with a game
    log row `item_drop_returned` (`Persistence.return_dropped_item/3`); the item state is unchanged. A map instance
    that is dead or does not answer after the delete gets no put-back: a dead instance lost the item with its game
    log row, a slow one still creates it; the handler closes the connection.
  - The OK of the first destroy menu opens the second; the OK of the second destroys the instance with a game log
    row `item_destroyed` (`Persistence.destroy_item/3`): `0x3001` (the cell empty), `0x3024`.
  - A `Persistence` call that finds the stored row different (`:mismatch`) or fails (`:database`) closes the
    connection with one `error` line; so does a failed put-back (the item is lost; its `item_dropped` row names it).

  Not built (milestone 4 and later): `ii_DropLot` (a part of a stack), cen on the ground, the chest-content and
  minimon branches of destroy, the second-bind-item refusal, the checks on state Pinata does not have (dead or riding
  mode, inventory lock, casting, KQ map), the `0x1035` behind a drop.
  """

  @behaviour Zone.Flow

  import Bitwise

  alias Proto.Packets.ItemBreakfailCmd
  alias Proto.Packets.ItemBreaksuccessCmd
  alias Proto.Packets.ItemDropAck
  alias Proto.Packets.ItemDropReq
  alias Proto.Packets.MenuServermenuAck
  alias Proto.Packets.MenuServermenuReq
  alias Proto.Packets.ServerMenu
  alias Zone.Items.Instance

  @type kind :: :drop | :destroy_first | :destroy_second
  @type menu :: {:item, kind(), Instance.t(), opened_at :: Zone.Grid.point()}
  @type verdict :: {:refuse, 0x303 | 0x30D | 0x30E} | :worn | {:drop | :destroy, Instance.t()}
  @type request ::
          {:open, Zone.Presence.t(), verdict()}
          | {:confirm, Zone.Presence.t(), Zone.Items.owner(), kind(), Instance.t(), Zone.Grid.point()}
  @type failure :: :mismatch | :database
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:refused, 0x302 | 0x303 | 0x30D | 0x30E}
          | {:worn, character_id :: pos_integer()}
          | {:menu, :drop | :destroy_first, Instance.t(), Zone.Grid.point()}
          | {:second, Instance.t(), Zone.Grid.point()}
          | {:cancelled, :too_far | :not_on_map}
          | {:dropped, Instance.t(), [struct()]}
          | {:not_dropped, :pool_full | :no_spot | :not_on_map, character_id :: pos_integer(), map :: binary()}
          | {:destroyed, Instance.t()}
          | {:failed, :drop | :destroy | :put_back, character_id :: pos_integer(), key :: pos_integer(), failure()}

  # the mini-house boxes: allowed only on a KQ map (Z04 §3.1)
  @house_boxes [3, 13, 14, 16]
  # the answer to an item menu counts within 1000 units of where it opened: dist² ≤ 1 000 000
  @menu_reach2 1_000_000
  # 0x3025: the original's error for every Cancel of an item menu (C01-B12)
  @cancelled 0x1829

  # shortcut: the texts of ScrString (ItemDropWarn, ItemBreakWarn0, ItemBreakWarn1) and of the entries are constants,
  # read them from the data directory when server menus get their milestone
  @titles %{
    drop: "Do you want to discard the item?",
    destroy_first: "If you discard this item, it will automatically be destroyed.",
    destroy_second: "Do you want to destory the selected item?"
  }

  @doc "The check of `0x3007` and of the answer `0x3C02` to an item menu in the world."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        %ItemDropReq{slot: location, lot: lot}
      ),
      do: {state, [ask({:open, p, verdict(items, location >>> 10, location &&& 0x3FF, lot)})]}

  def packet(
        %Zone.Handler{
          step: :in_world,
          presence: %Zone.Presence{} = p,
          items: %Zone.Items{} = items,
          menu: {:item, kind, %Instance{} = instance, at}
        } = state,
        %MenuServermenuAck{reply: 0}
      ) do
    state = %{state | menu: :none}

    if Zone.Items.fetch(items, instance.box, instance.slot) == {:ok, instance},
      do: {state, [ask({:confirm, p, items.owner, kind, instance, at})]},
      else: {state, [{:log, :debug, "item menu answer dropped: the cell changed"}, cancel()]}
  end

  def packet(%Zone.Handler{step: :in_world, menu: {:item, _kind, _instance, _at}} = state, %MenuServermenuAck{}),
    do: {%{state | menu: :none}, [cancel()]}

  defp ask(request), do: {:perform, {:drop, request}}

  defp cancel, do: {:send, %ItemBreakfailCmd{error: @cancelled}}

  # checks 2 to 5 of Z04 §3.1 on the item state
  defp verdict(_items, box, _slot, _lot) when box in @house_boxes, do: {:refuse, 0x30E}
  defp verdict(_items, box, _slot, _lot) when box not in [8, 9], do: {:refuse, 0x303}

  defp verdict(items, box, slot, lot) do
    with {:ok, instance} <- Zone.Items.fetch(items, box, slot),
         {:ok, belong} <- Zone.Items.belong(instance) do
      belonged(instance, belong, lot)
    else
      {:error, _empty_unknown_or_invalid} -> {:refuse, 0x303}
      :error -> {:refuse, 0x30D}
    end
  end

  defp belonged(%Instance{box: 8}, %{no_drop: no_drop}, _lot) when no_drop != 0, do: {:refuse, 0x30D}

  defp belonged(%Instance{}, %{no_drop: no_drop, no_delete: no_delete}, _lot) when no_drop != 0 and no_delete != 0,
    do: {:refuse, 0x30D}

  defp belonged(%Instance{} = instance, %{no_drop: no_drop}, _lot) when no_drop != 0, do: {:destroy, instance}
  defp belonged(%Instance{box: 8}, _belong, _lot), do: :worn
  defp belonged(%Instance{lot: have}, _belong, lot) when have > lot, do: {:refuse, 0x303}
  defp belonged(%Instance{} = instance, _belong, _lot), do: {:drop, instance}

  @doc "Runs a drop request in the connection process: the map check and the opening of a menu, or a confirmation."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:open, %Zone.Presence{} = p, verdict}) do
    case Zone.Presence.current(p) do
      {:ok, live} -> if can_item?(live.map), do: opened(verdict, p, live), else: {:refused, 0x30E}
      {:error, :not_on_map} -> {:refused, 0x302}
      {:error, reason} when reason in [:map_lost, :map_timeout] -> {:error, reason}
    end
  end

  def perform({:confirm, %Zone.Presence{} = p, owner, kind, instance, at}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{x: x, y: y} = live} ->
        if dist2({x, y}, at) <= @menu_reach2,
          do: confirmed(kind, p, owner, instance, live),
          else: {:cancelled, :too_far}

      {:error, :not_on_map} ->
        {:cancelled, :not_on_map}

      {:error, reason} when reason in [:map_lost, :map_timeout] ->
        {:error, reason}
    end
  end

  defp can_item?(map) do
    case GameData.lookup(GameData.FieldList, :map_id_client, map) do
      [%{can_item: can_item} | _] -> can_item != 0
      [] -> false
    end
  end

  defp opened({:refuse, code}, _p, _live), do: {:refused, code}
  defp opened(:worn, p, _live), do: {:worn, p.character_id}
  defp opened({:drop, instance}, _p, live), do: {:menu, :drop, instance, {live.x, live.y}}
  defp opened({:destroy, instance}, _p, live), do: {:menu, :destroy_first, instance, {live.x, live.y}}

  defp confirmed(:destroy_first, _p, _owner, instance, live), do: {:second, instance, {live.x, live.y}}

  defp confirmed(:destroy_second, p, owner, instance, live) do
    case Persistence.destroy_item(owner, Zone.Items.stored(instance), live.map) do
      :ok -> {:destroyed, instance}
      {:error, reason} -> {:failed, :destroy, p.character_id, instance.key, reason}
    end
  end

  defp confirmed(:drop, p, owner, instance, live) do
    with {:ok, {_info, server}} <- GameData.item(instance.item_id),
         :ok <- Persistence.drop_item(owner, Zone.Items.stored(instance), live.map) do
      times = %{looting: max(server.looting, 0), vanish: max(server.vanish, 0)}
      on_ground(Zone.Presence.drop(p, instance, times), p, owner, instance, live)
    else
      # a loaded instance has its item row: new/2 of Zone.Items checked it
      :error -> {:cancelled, :not_on_map}
      {:error, reason} -> {:failed, :drop, p.character_id, instance.key, reason}
    end
  end

  defp on_ground({:ok, packets}, _p, _owner, instance, _live), do: {:dropped, instance, packets}

  defp on_ground({:error, reason}, _p, _owner, _instance, _live) when reason in [:map_lost, :map_timeout],
    do: {:error, reason}

  defp on_ground({:error, reason}, p, owner, instance, live) when reason in [:pool_full, :no_spot, :not_on_map] do
    case Persistence.return_dropped_item(owner, Zone.Items.stored(instance), live.map) do
      :ok -> {:not_dropped, reason, p.character_id, live.map}
      {:error, failure} -> {:failed, :put_back, p.character_id, instance.key, failure}
    end
  end

  @doc """
  The answer to the result of a drop request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler
  answers both). The log line comes before the send it belongs to.
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:refused, code}), do: {state, [ack(code)]}

  def result(state, {:worn, id}),
    do: {state, [{:log, :debug, "item drop refused: character #{id}: a worn item cannot be dropped yet"}, ack(0x302)]}

  def result(%Zone.Handler{menu: menu} = state, {:menu, _kind, _instance, _at}) when menu != :none,
    do: {state, [ack(0x13C1)]}

  def result(state, {:menu, kind, instance, at}),
    do: {%{state | menu: {:item, kind, instance, at}}, [{:send, menu(kind, at)}, ack(0x301)]}

  def result(state, {:second, instance, at}),
    do: {%{state | menu: {:item, :destroy_second, instance, at}}, [{:send, menu(:destroy_second, at)}]}

  def result(state, {:cancelled, :too_far}),
    do: {state, [{:log, :debug, "item menu answer dropped: too far from where the menu opened"}, cancel()]}

  def result(state, {:cancelled, :not_on_map}),
    do: {state, [{:log, :debug, "item menu answer dropped: not on the map"}, cancel()]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:dropped, instance, packets}) do
    state = %{state | items: Zone.Items.delete(items, instance.box, instance.slot)}
    {state, [emptied(instance)] ++ for(p <- packets, do: {:send, p}) ++ [ack(0x301)]}
  end

  def result(state, {:not_dropped, :pool_full, id, map}),
    do:
      {state,
       [{:log, :warning, "item drop refused: character #{id}, map #{map}: no free ground item handle"}, ack(0x304)]}

  def result(state, {:not_dropped, :no_spot, id, map}),
    do: {state, [{:log, :debug, "item drop refused: character #{id}, map #{map}: no free spot"}, ack(0x305)]}

  def result(state, {:not_dropped, :not_on_map, id, _map}),
    do: {state, [{:log, :debug, "item drop refused: character #{id}: not on the map"}, ack(0x305)]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:destroyed, instance}) do
    state = %{state | items: Zone.Items.delete(items, instance.box, instance.slot)}
    {state, [emptied(instance), {:send, %ItemBreaksuccessCmd{}}]}
  end

  def result(state, {:failed, :drop, id, key, reason}),
    do: {state, [{:close, :error, "item drop failed: character #{id}, item key #{key}: #{failure(reason)}"}]}

  def result(state, {:failed, :destroy, id, key, reason}),
    do: {state, [{:close, :error, "item destroy failed: character #{id}, item key #{key}: #{failure(reason)}"}]}

  def result(state, {:failed, :put_back, id, key, reason}),
    do:
      {state,
       [{:close, :error, "item drop failed: character #{id}, item key #{key}: not put back: #{failure(reason)}"}]}

  defp ack(code), do: {:send, %ItemDropAck{error: code}}

  defp emptied(%Instance{box: box, slot: slot}), do: {:send, Zone.Items.cell_change({box, slot}, {box, slot}, :empty)}

  defp failure(:mismatch), do: "the stored item differs"
  defp failure(:database), do: "database failure"

  @doc "The confirmation menu `0x3C01` of an item menu at the player's position."
  @spec menu(kind(), Zone.Grid.point()) :: MenuServermenuReq.t()
  def menu(kind, {x, y}) do
    %MenuServermenuReq{
      title: Map.fetch!(@titles, kind),
      priority: 0,
      npc_handle: 0xFFFF,
      x: x,
      y: y,
      limit_range: 1000,
      menus: [%ServerMenu{reply: 0, string: "OK"}, %ServerMenu{reply: 1, string: "Cancel"}]
    }
  end

  defp dist2({ax, ay}, {bx, by}), do: (ax - bx) * (ax - bx) + (ay - by) * (ay - by)
end
