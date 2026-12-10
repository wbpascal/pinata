defmodule Zone.Presence do
  @moduledoc """
  The Zone connection's side of the seam to its map instance: what a connection keeps about its player for one map
  entry, and every call it makes to `Zone.MapInstance`.

  A presence holds the map instance process, the object handle, the world number, the character id, the name, the
  admin level and the monotonic millisecond of the map entry. These are fixed for one map entry. Everything else
  (level, map, position) is read from the live player on the map instance at the moment of use (`current/1`). The
  item instances and the cen are read at every map login (`enter/3`, `Zone.Items.load/3`) and held by the
  connection's handler state, not by the presence; the map instance holds only the equipment look.

  The two exits keep their own order:

  - A leave (`leave/1`) removes the player from the map, then saves the removed player with the play minutes since
    the map entry and the logout time. It is never refused: a failed save leaves the player off the map.
  - A map change (`depart/2`, `relocate/3`, `hand_over/4`) saves first, then removes or moves the player. A failed
    save refuses the change and the player stays where it was.

  Every call to the map instance goes through one guarded call, which tells two cases apart
  (`t:unanswered/0`); the caller writes the one log line:

  - A map instance that is dead or dies during the call yields `{:error, :map_lost}`. The connection closes and
    nothing is saved: the dead instance took the live player with it. The stay gets the game log row `world_lost`
    (`lost/2`).
  - A map instance that is alive but does not answer in 5 s (`Zone.MapInstance`, application environment key
    `:map_call_ms`) yields `{:error, :map_timeout}`; the request stays in its mailbox. The connection closes but keeps
    its presence, so the leave of `Zone.Handler.terminate/1` (`leave/1`, one more call of at most 5 s) removes and
    saves the player if the map instance answers that call; if it does not, the stay gets the game log row
    `world_lost` and nothing is saved. The two removals of a map change (`depart/2`, the old
    instance in `hand_over/4`) are the exception: that leave would find the player gone, so the connection saves
    the leave itself and returns `t:removal_timeout/0`.

  A late enter: an `enter/2` of the map entry that timed out needs nothing, the connection closes and the monitor
  of the map instance removes the late player. An `enter/3` on a map change target that timed out is followed by
  `Zone.MapInstance.discard/3`, which is behind the enter in the target's mailbox and takes the late player out again.

  Delivery: `Zone.MapInstance` names the mode of each operation in its spec. In reply mode
  (`t:Zone.MapInstance.in_reply/0`: `login_complete/1`, `inform/2`, `chat/3`, `drop/3`, `pick_up/3`, `heal/3`) the
  packets for the caller come in the reply. In mailbox mode (`t:Zone.MapInstance.in_mailbox/0`: `move/4`, `stop/2`,
  `action/2`) the map instance sent them to the connection before it replied; the one drain of this module takes them
  from the mailbox right after the call, so they are sent before the connection reads its next frame. Both return `{:ok,
  packets}`.

  Every function runs in the connection process (`Zone.Handler.perform/1`, which also runs `perform/1` of the flow
  modules `Zone.Link`, `Zone.GmCommand`, `Zone.NpcMenu`, `Zone.Drop`, `Zone.PickUp`, `Zone.SoulStone`, `Zone.ShopTrade`,
  `Zone.RenameItem`, `Zone.ItemUse`, `Zone.ItemMove` and `Zone.Equip`, and `Zone.Handler.terminate/1`).
  """

  @enforce_keys [:map, :handle, :world_no, :character_id, :name, :admin_level, :entered_at]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          map: pid(),
          handle: 8000..9499,
          world_no: Cluster.Registry.world_id(),
          character_id: pos_integer(),
          name: binary(),
          admin_level: non_neg_integer(),
          entered_at: integer()
        }

  @type save_failure :: {:save, :not_found | :database}

  @typedoc """
  A call the map instance did not answer: it is dead or died during the call (`:map_lost`), or it is alive and did
  not answer in 5 s (`:map_timeout`).
  """
  @type unanswered :: :map_lost | :map_timeout

  @typedoc """
  A removal of the player that the map instance did not answer in 5 s (`depart/2`, the old instance in
  `hand_over/4`). The removal stays in the mailbox of the map instance and runs before any later call, so a leave
  on the way out would find the player gone and save nothing. The connection has therefore made the leave itself,
  from the player it fetched before the change; the tuple carries the result of that leave. The presence is over.
  """
  @type removal_timeout :: {:removal_timeout, {:ok, Zone.Player.t()} | {:error, save_failure()}}
  @type entry_failure ::
          :not_found | :database | :no_map | :game_data | :no_block_data | :full | :no_free_cell | unanswered()

  @doc """
  The map entry of a connection (`conn`, peer `address`). Both kinds read the item instances and the cen of the
  character from the database (`Zone.Items.load/3`); the presence does not hold them, the handler state does. A
  first entry then loads the character (`Persistence.load_character/3`), a map change takes the parked player of the
  reservation (`Zone.Player.arrive/4`) and replaces its equipment look by the one read. The player enters the map
  instance of the entry, which the connection then monitors. Returns the presence, the entered player and the item
  state.
  """
  @spec enter(Cluster.Reservation.Entry.t(), String.t(), pid()) ::
          {:ok, t(), Zone.Player.t(), Zone.Items.t()} | {:error, entry_failure()}
  def enter(%Cluster.Reservation.Entry{kind: :map_change} = entry, address, conn) do
    result =
      with {:ok, items} <- Zone.Items.load(entry.world_no, entry.user_no, entry.character_id),
           {:ok, map} <- whereis(entry.world_no, entry.map),
           {:ok, player} <- Zone.Player.arrive(entry.player, entry, address, conn) do
        place(map, %{player | equipment: Zone.Items.equipment(items)}, items)
      end

    entered(result, entry)
  end

  # Items first: a failed item read leaves no world_entered game log row. A failure after the load ends the stay
  # that load_character opened: the row world_lost (entry_failed).
  def enter(%Cluster.Reservation.Entry{kind: :first_entry} = entry, address, conn) do
    with {:ok, items} <- Zone.Items.load(entry.world_no, entry.user_no, entry.character_id),
         {:ok, character} <- Persistence.load_character(entry.world_no, entry.user_no, entry.character_id) do
      result =
        with {:ok, map} <- whereis(entry.world_no, entry.map),
             {:ok, player} <- Zone.Player.new(character, Zone.Items.equipment(items), entry, address, conn) do
          place(map, player, items)
        end

      entered(result, entry)
    end
  end

  # the stay is open (loaded at the first entry, or open since the map change parked the player): a failed entry
  # ends it with the game log row world_lost
  defp entered({:ok, _presence, _player, _items} = ok, _entry), do: ok

  defp entered({:error, _reason} = failed, entry) do
    _ = Persistence.record_world_lost(entry.world_no, entry.character_id, :entry_failed)
    failed
  end

  @doc """
  The stay in the world ended without a leave save (the map instance was lost or the
  session refused the map change): writes the game log row `world_lost` with the reason. A failed
  write is logged by `Persistence` and changes nothing here.
  """
  @spec lost(t(), Persistence.lost_reason()) :: :ok
  def lost(%__MODULE__{} = p, reason) do
    _ = Persistence.record_world_lost(p.world_no, p.character_id, reason)
    :ok
  end

  @doc "The live player on the map instance, its mover stepped to now."
  @spec current(t()) :: {:ok, Zone.Player.t()} | {:error, :not_on_map | unanswered()}
  def current(%__MODULE__{} = p) do
    case guarded(fn -> Zone.MapInstance.player(p.map, p.handle) end) do
      {:ok, {:ok, player}} -> {:ok, player}
      {:ok, :error} -> {:error, :not_on_map}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "The player has loaded the map (`0x1803`); reply mode."
  @spec login_complete(t()) :: {:ok, [struct()]} | {:error, :not_entered | unanswered()}
  def login_complete(%__MODULE__{} = p) do
    case guarded(fn -> Zone.MapInstance.login_complete(p.map, p.handle) end) do
      {:ok, {:ok, packets}} -> {:ok, packets}
      {:ok, {:error, :not_entered}} -> {:error, :not_entered}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "The heal of an item use (`Zone.MapInstance.heal/4`): the `0x240E` / `0x240F` for the player; reply mode."
  @spec heal(t(), non_neg_integer(), non_neg_integer()) :: {:ok, [struct()]} | {:error, :not_on_map | unanswered()}
  def heal(%__MODULE__{} = p, hp, sp) do
    case guarded(fn -> Zone.MapInstance.heal(p.map, p.handle, hp, sp) end) do
      {:ok, {:ok, packets}} -> {:ok, packets}
      {:ok, {:error, :not_entered}} -> {:error, :not_on_map}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "The new equipment look after an equip or unequip (`Zone.MapInstance.equipment/4`); the caller gets no packet."
  @spec equip(t(), Persistence.Equipment.t(), [Zone.Equipment.change()]) :: :ok | {:error, :not_on_map | unanswered()}
  def equip(%__MODULE__{} = p, %Persistence.Equipment{} = look, changes) when is_list(changes) do
    case guarded(fn -> Zone.MapInstance.equipment(p.map, p.handle, look, changes) end) do
      {:ok, :ok} -> :ok
      {:ok, {:error, :not_entered}} -> {:error, :not_on_map}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "The answer to `0x1C01` for an object handle; reply mode."
  @spec inform(t(), non_neg_integer()) :: {:ok, [struct()]} | {:error, unanswered()}
  def inform(%__MODULE__{} = p, handle), do: guarded(fn -> Zone.MapInstance.inform(p.map, p.handle, handle) end)

  @doc "A chat line of the player; reply mode."
  @spec chat(t(), :normal | :shout, Zone.Chat.line()) :: {:ok, [struct()]} | {:error, unanswered()}
  def chat(%__MODULE__{} = p, kind, line), do: guarded(fn -> Zone.MapInstance.chat(p.map, p.handle, kind, line) end)

  @doc "Puts an item instance of the player on the ground; reply mode."
  @spec drop(t(), Zone.Items.Instance.t(), Zone.GroundItem.times()) ::
          {:ok, [struct()]} | {:error, :not_on_map | :pool_full | :no_spot | unanswered()}
  def drop(%__MODULE__{} = p, %Zone.Items.Instance{} = instance, times) do
    case guarded(fn -> Zone.MapInstance.drop(p.map, p.handle, instance, times) end) do
      {:ok, {:ok, packets}} -> {:ok, packets}
      {:ok, {:error, :not_entered}} -> {:error, :not_on_map}
      {:ok, {:error, reason}} when reason in [:pool_full, :no_spot] -> {:error, reason}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @type pick_refusal :: :not_on_map | :unknown | :not_pickable | :too_far | :no_right

  @doc "The ground item the player may pick up, with the stepped player (`Zone.MapInstance.ground_item/3`)."
  @spec ground_item(t(), non_neg_integer()) ::
          {:ok, {Zone.GroundItem.t(), Zone.Player.t()}} | {:error, pick_refusal() | unanswered()}
  def ground_item(%__MODULE__{} = p, item_handle) do
    case guarded(fn -> Zone.MapInstance.ground_item(p.map, p.handle, item_handle) end) do
      {:ok, {:ok, item, player}} -> {:ok, {item, player}}
      {:ok, {:error, reason}} -> {:error, pick_refusal(reason)}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "Takes the ground item of the handle with the instance key out of the map instance; reply mode."
  @spec pick_up(t(), non_neg_integer(), pos_integer()) ::
          {:ok, [struct()]} | {:error, pick_refusal() | unanswered()}
  def pick_up(%__MODULE__{} = p, item_handle, key) do
    case guarded(fn -> Zone.MapInstance.pick_up(p.map, p.handle, item_handle, key) end) do
      {:ok, {:ok, packets}} -> {:ok, packets}
      {:ok, {:error, reason}} -> {:error, pick_refusal(reason)}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  defp pick_refusal(:not_entered), do: :not_on_map
  defp pick_refusal(reason) when reason in [:unknown, :not_pickable, :too_far, :no_right], do: reason

  @doc "A walk or run request; mailbox mode."
  @spec move(t(), :walk | :run, Zone.Grid.point(), Zone.Grid.point()) :: {:ok, [struct()]} | {:error, unanswered()}
  def move(%__MODULE__{} = p, kind, from, to),
    do: in_mailbox(fn -> Zone.MapInstance.move(p.map, p.handle, kind, from, to) end)

  @doc "A stop request; mailbox mode."
  @spec stop(t(), Zone.Grid.point()) :: {:ok, [struct()]} | {:error, unanswered()}
  def stop(%__MODULE__{} = p, loc), do: in_mailbox(fn -> Zone.MapInstance.stop(p.map, p.handle, loc) end)

  @doc "An action of the player (`t:Zone.MapInstance.action/0`); mailbox mode."
  @spec action(t(), Zone.MapInstance.action()) :: {:ok, [struct()]} | {:error, unanswered()}
  def action(%__MODULE__{} = p, action), do: in_mailbox(fn -> Zone.MapInstance.action(p.map, p.handle, action) end)

  @doc "The NPC the player clicked and the player's position; `{:error, :no_npc}` when there is none in reach."
  @spec npc(t(), non_neg_integer()) :: {:ok, {Zone.Npc.t(), Zone.Grid.point()}} | {:error, :no_npc | unanswered()}
  def npc(%__MODULE__{} = p, npc_handle) do
    case guarded(fn -> Zone.MapInstance.npc(p.map, p.handle, npc_handle) end) do
      {:ok, {:ok, npc, point}} -> {:ok, {npc, point}}
      {:ok, :error} -> {:error, :no_npc}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "Whether the player stands within 1000 units of a shown NPC of the mob name."
  @spec near_npc(t(), binary()) :: {:ok, boolean()} | {:error, unanswered()}
  def near_npc(%__MODULE__{} = p, mob_name),
    do: guarded(fn -> Zone.MapInstance.near_npc?(p.map, p.handle, mob_name) end)

  @doc "A free point of the player's map (`&linkto` without argument)."
  @spec free_spot(t()) :: {:ok, Zone.Grid.point()} | {:error, :no_free_spot | unanswered()}
  def free_spot(%__MODULE__{} = p) do
    case guarded(fn -> Zone.MapInstance.free_spot(p.map) end) do
      {:ok, {:ok, point}} -> {:ok, point}
      {:ok, :error} -> {:error, :no_free_spot}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  @doc "The periodic save of the live player; it stays on the map."
  @spec auto_save(t()) :: :ok | {:error, save_failure() | :not_on_map | unanswered()}
  def auto_save(%__MODULE__{} = p) do
    with {:ok, player} <- current(p), do: save(player, :auto)
  end

  @doc """
  The leave: the player is removed from the map, then saved with the play minutes and the logout time. Never
  refused: after a failed save the player is off the map. Returns the removed player. A removal that fails (the map
  instance lost or silent, the player not on the map) saves nothing and writes the game log row `world_lost` with
  that reason.
  """
  @spec leave(t()) :: {:ok, Zone.Player.t()} | {:error, save_failure() | :not_on_map | unanswered()}
  def leave(%__MODULE__{} = p) do
    case remove(p.map, p.handle) do
      {:ok, removed} ->
        with :ok <- save(removed, {:leave, minutes(p)}), do: {:ok, removed}

      {:error, reason} = failed when reason in [:map_lost, :map_timeout, :not_on_map] ->
        :ok = lost(p, reason)
        failed
    end
  end

  @doc "The leave after the map instance stopped in order: the snapshot it sent is saved; no map call."
  @spec leave_stopped(t(), Zone.Player.t()) :: {:ok, Zone.Player.t()} | {:error, save_failure()}
  def leave_stopped(%__MODULE__{} = p, %Zone.Player{} = snapshot) do
    with :ok <- save(snapshot, {:leave, minutes(p)}), do: {:ok, snapshot}
  end

  @doc """
  A map change inside the map instance (`0x1809`): `current` (the live player) is saved, then moved to the point.
  A failed save refuses the change; the player stays.
  """
  @spec relocate(t(), Zone.Player.t(), Zone.Grid.point()) ::
          {:ok, Zone.Player.t()} | {:error, save_failure() | :not_on_map | :no_free_cell | unanswered()}
  def relocate(%__MODULE__{} = p, %Zone.Player{} = current, point) do
    with :ok <- save(current, :auto), do: move_inside(p, point)
  end

  defp move_inside(p, point) do
    case guarded(fn -> Zone.MapInstance.relocate(p.map, p.handle, point) end) do
      {:ok, {:ok, moved}} -> {:ok, moved}
      {:ok, {:error, reason}} -> {:error, reason}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  # Known limit (issue 176): the save stores the player fetched before the change, the reservation parks the newer
  # snapshot the removal returns. Closing the gap would mean putting the player back on the map after a failed save,
  # which sends disappear and appear packets. Harmless for items (issue 159: no item or cen in the periodic save).
  @doc """
  A map change to another Zone connection (`0x180A`): `current` (the live player) is saved with the play minutes and
  the logout time (kind `{:map_change, minutes}`, no game log row), then removed from the map. A failed save refuses
  the change; the player stays. Returns the removed player, the one the reservation parks. A removal the map
  instance does not answer in 5 s is `{:error, {:removal_timeout, _}}`: the connection saved the leave itself
  (`{:leave, 0}`: the `world_left` row and the logout time; the minutes are in the save before the removal).
  """
  @spec depart(t(), Zone.Player.t()) ::
          {:ok, Zone.Player.t()} | {:error, save_failure() | :not_on_map | :map_lost | removal_timeout()}
  def depart(%__MODULE__{} = p, %Zone.Player{} = current) do
    with :ok <- save(current, {:map_change, minutes(p)}) do
      case remove(p.map, p.handle) do
        {:ok, removed} -> {:ok, removed}
        {:error, :not_on_map} = gone -> gone
        {:error, :map_lost} = lost -> lost
        # the minutes are saved already: the leave adds none
        {:error, :map_timeout} -> {:error, {:removal_timeout, leave_unanswered(current, 0)}}
      end
    end
  end

  @doc """
  A map change to another map instance of this node on the same connection (`0x1809`): `current` (the live player)
  is saved (`:auto`), entered into the target instance of `map_name` under its handle at the point, then removed from
  the old instance. Returns the new presence (the target monitored) and the entered player. A failed save or no free
  cell refuses the change; a target that cannot take the player is `{:error, :unavailable}` (the caller falls back to
  the reconnect). A target that does not answer the enter in 5 s is `{:error, :unavailable}` too, after
  `Zone.MapInstance.discard/3` took a late player out of it again. An old instance that does not answer the removal in
  5 s: the player is taken out of the target again and the result is `{:error, {:removal_timeout, _}}`; the
  connection saved the leave itself (`{:leave, minutes}`).
  """
  @spec hand_over(t(), Zone.Player.t(), binary(), Zone.Grid.point()) ::
          {:ok, t(), Zone.Player.t()}
          | {:error, save_failure() | :no_free_cell | :not_on_map | :map_lost | removal_timeout() | :unavailable}
  def hand_over(%__MODULE__{} = p, %Zone.Player{} = current, map_name, {x, y}) do
    with {:ok, target} <- whereis(p.world_no, map_name),
         {:ok, arriving} <-
           Zone.Player.arrive(current, %{kind: :map_change, map: map_name, x: x, y: y}, current.address, current.conn),
         :ok <- save(current, :auto),
         {:ok, entered} <- enter_as(target, %{arriving | handle: p.handle}, p.handle) do
      swap(p, target, current, entered)
    else
      {:error, {:save, _reason}} = refused ->
        refused

      {:error, :no_free_cell} = refused ->
        refused

      # the target cannot take the player: the caller falls back to the reconnect (0x180A)
      {:error, reason}
      when reason in [:no_map, :game_data, :no_block_data, :full, :handle_taken, :map_lost, :map_timeout] ->
        {:error, :unavailable}
    end
  end

  # removed from the old instance, or taken out of the target again
  defp swap(p, target, current, entered) do
    case remove(p.map, p.handle) do
      {:ok, _left} ->
        _ = Process.monitor(target)
        {:ok, %{p | map: target}, entered}

      # the removal is in the old instance's mailbox: the connection leaves by itself
      {:error, :map_timeout} ->
        _ = remove(target, p.handle)
        {:error, {:removal_timeout, leave_unanswered(current, minutes(p))}}

      {:error, reason} when reason in [:not_on_map, :map_lost] ->
        _ = remove(target, p.handle)
        {:error, reason}
    end
  end

  defp place(map, player, items) do
    case guarded(fn -> Zone.MapInstance.enter(map, player) end) do
      {:ok, {:ok, entered}} ->
        _ = Process.monitor(map)

        {:ok,
         %__MODULE__{
           map: map,
           handle: entered.handle,
           world_no: entered.world_no,
           character_id: entered.character.id,
           name: entered.character.name,
           admin_level: entered.admin_level,
           entered_at: Clock.monotonic_time(:millisecond)
         }, entered, items}

      {:ok, {:error, reason}} ->
        {:error, reason}

      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] ->
        unanswered
    end
  end

  defp enter_as(target, player, handle) do
    case guarded(fn -> Zone.MapInstance.enter(target, player, handle) end) do
      {:ok, {:ok, entered}} ->
        {:ok, entered}

      {:ok, {:error, reason}} ->
        {:error, reason}

      {:error, :map_lost} = lost ->
        lost

      # the enter is still in the target's mailbox: the discard behind it takes a late player out again
      {:error, :map_timeout} = timeout ->
        :ok = Zone.MapInstance.discard(target, handle, self())
        timeout
    end
  end

  defp remove(map, handle) do
    case guarded(fn -> Zone.MapInstance.leave(map, handle) end) do
      {:ok, {:ok, player}} -> {:ok, player}
      {:ok, :error} -> {:error, :not_on_map}
      {:error, reason} = unanswered when reason in [:map_lost, :map_timeout] -> unanswered
    end
  end

  defp whereis(world_no, name) do
    case Zone.MapInstance.whereis(world_no, name) do
      {:ok, pid} -> {:ok, pid}
      :error -> {:error, :no_map}
    end
  end

  defp save(%Zone.Player{} = p, kind) do
    case Persistence.save_character(p.world_no, p.character.id, Zone.Player.saved(p), kind) do
      :ok -> :ok
      {:error, reason} -> {:error, {:save, reason}}
    end
  end

  # The leave the connection makes itself after a removal the map instance did not answer (t:removal_timeout/0):
  # the player fetched before the change, saved as a leave with the play minutes that are not saved yet.
  defp leave_unanswered(%Zone.Player{} = current, minutes) do
    with :ok <- save(current, {:leave, minutes}), do: {:ok, current}
  end

  # max/2: a test clock can be set back while a connection is still in the world.
  defp minutes(p), do: max(div(Clock.monotonic_time(:millisecond) - p.entered_at, 60_000), 0)

  # Mailbox mode (Zone.MapInstance.in_mailbox/0): the map instance sent the caller's packets before it replied, one
  # sender, so they are in the mailbox now. Taken here, they are sent before the connection reads its next frame.
  defp in_mailbox(call) do
    with {:ok, _reply} <- guarded(call), do: {:ok, pushed([])}
  end

  defp pushed(acc) do
    receive do
      {:cluster, {:packets, packets}} -> pushed(acc ++ packets)
    after
      0 -> acc
    end
  end

  # The one guarded call: a map instance that is dead or dies during the call is :map_lost; one that is alive and
  # does not answer in time (Zone.MapInstance, 5 s) is :map_timeout. Its request stays in its mailbox.
  defp guarded(call) do
    {:ok, call.()}
  catch
    :exit, {:timeout, {GenServer, :call, _args}} -> {:error, :map_timeout}
    :exit, _reason -> {:error, :map_lost}
  end
end
