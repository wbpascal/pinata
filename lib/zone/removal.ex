defmodule Zone.Removal do
  @moduledoc """
  Item instances the server removes although no player asked for it (flow: `docs/technical/flows/item-removal.md`):
  the expired ones and the KQ items (`sp_ChargedItemLimitCheck` @ FUN_00451530, Z24 §6, Z09 §2.4; `sp_RemoveKQItem`
  @ FUN_0050f8c0, Z16 §2.6; capture-validation §21.2 and §29.2; issues 164 points 8 and 9, 173 "KQ items", 166
  point 9).

  `Zone.Removal` has the shape of a flow module (`Zone.Flow`, tag `:removal`, rule: `docs/technical/flow-modules.md`)
  without `packet/2`: no client packet starts it, the server does. `login_complete/1` (after the burst of every
  `0x1803`) and `timer/1` (the message `{:timer, :expiry}`) are the pure entries; they hand the request to the
  impure `perform/1`, and `result/2` replaces the item state and sends the packets. The module changes the state
  fields `items` and `expiry_timer?` of `Zone.Handler`.

  ## Expire

  Once a minute the connection removes every instance of the inventory (box 9), the equipment (box 8) and, while
  the account storage is open, box 6 whose end time has passed. An instance is expired as in the original: the
  end time is compared by the minute and must be strictly earlier than now
  (`floor(expires_at / 60) < floor(now / 60)`, now from `Clock.system_time/1`); no end time never expires.

  The timer chain: one per connection. The first `0x1803` arms it (60 000 ms, `Clock.send_after/3`), so the first
  check comes 60 s after the map has loaded and never in the entry burst. Every check that runs re-arms it. A timer
  message that arrives while the connection is not `:in_world` (a `0x1809` in progress, `:left`) runs no check and
  ends the chain (`expiry_timer?: false`); the next `0x1803` arms it again. After a `0x1809` on the same
  connection the running timer continues.

  ## KQ items

  After every `0x1803` (after the burst of the login-complete) every instance of the inventory and the equipment
  whose `ItemInfoServer.KQItem` is not 0 is removed. Every map counts as a map that is not a Kingdom Quest map. The
  account storage is not walked.

  ## What a removal does

  All instances of one check are deleted in one transaction (`Persistence.remove_items/3`, ascending key order),
  each with a game log row (`item_expired` or `kq_item_removed`, no map). Then the client gets `0x3001` (boxes 9 and
  6) or `0x3002` (box 8) with item `0xFFFF`, the cell naming itself as the other cell (captured:
  `0x3001 {0x241B, 0x241B, 0xFFFF}`), in the order box 9, box 8, box 6. A worn piece also gives the map instance the
  new equipment look (`Zone.Presence.equip/3`), which sends `0x1C04` to the players in sight. No client text. The
  `0x3002` of a worn piece is captured in `26_11_15_idle_in_world` (lines 165 and 166: `082008ffff`, `192019ffff`, the exchange field names the slot itself). A success writes one `debug` line
  (`items expired: character <id>, <n> item instances`, `KQ items removed: character <id>, <n> item instances`).

  A stored state that differs (`:mismatch`) or a database failure closes the connection with one `error` line
  (`item expiry failed: character <id>, <reason>`, `KQ item removal failed: …`) and sends nothing. After a
  successful write a lost or silent map instance closes the connection through the handler; a player that is not
  on the map counts as done. Occupants that are `:unknown` or `:invalid` are never checked and never removed.

  ## Not built / differences

  The original runs the check at the minute change of the WorldManager and writes no game log row. A mount in use is
  not exempt (no riding yet, milestone 9). The mini-house bag (box 12) and the action-item box are not loaded. A
  closed account storage, a character that is not in the world, the buy-back list and ground items are not checked.
  `sp_KQItemDrop` and the KQ maps wait for milestone 10. Until its check an expired instance stays usable and
  wearable (kept from the original).
  """

  alias Zone.Items
  alias Zone.Items.Instance

  @check_ms 60_000
  @inventory 9
  @equipment 8
  @storage 6

  @type kind :: :expired | :kq
  @type request ::
          {:login, Zone.Presence.t(), Items.t(), arm? :: boolean()}
          | {:minute, Zone.Presence.t(), Items.t()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | :nothing
          | {:removed, kind(), [Instance.t()]}
          | {:failed, kind(), character_id :: pos_integer(), :mismatch | :database}

  @doc "After the burst of a `0x1803`: arms the timer when it is not running and removes the KQ items."
  @spec login_complete(Zone.Handler.t()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def login_complete(%Zone.Handler{presence: %Zone.Presence{} = p, items: %Items{} = items} = state),
    do: {%{state | expiry_timer?: true}, [{:perform, {:removal, {:login, p, items, not state.expiry_timer?}}}]}

  def login_complete(%Zone.Handler{} = state), do: {state, []}

  @doc "The per-minute timer message: the check of an in-world connection, else the end of the timer chain."
  @spec timer(Zone.Handler.t()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def timer(%Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Items{} = items} = state),
    do: {state, [{:perform, {:removal, {:minute, p, items}}}]}

  def timer(%Zone.Handler{} = state), do: {%{state | expiry_timer?: false}, []}

  @doc "The expired instances of the boxes 9, 8 and 6 (in that order, each by slot) at `now` (Unix seconds)."
  @spec expired(Items.t(), integer()) :: [Instance.t()]
  def expired(%Items{} = items, now) when is_integer(now) do
    for box <- [@inventory, @equipment, @storage],
        %Instance{expires_at: %DateTime{} = at} = instance <- Items.instances(items, box),
        Integer.floor_div(DateTime.to_unix(at), 60) < Integer.floor_div(now, 60),
        do: instance
  end

  @doc "The KQ items of the boxes 9 and 8 (`ItemInfoServer.KQItem` not 0), in that order, each by slot."
  @spec kq(Items.t()) :: [Instance.t()]
  def kq(%Items{} = items) do
    for box <- [@inventory, @equipment],
        %Instance{} = instance <- Items.instances(items, box),
        {:ok, {_info, server}} = GameData.item(instance.item_id),
        server.kq_item != 0,
        do: instance
  end

  @doc "The item state without the instances, their packets in the given order and the changes of the equipment look."
  @spec applied(Items.t(), [Instance.t()]) :: {Items.t(), [struct()], [Zone.Equipment.change()]}
  def applied(%Items{} = items, instances) do
    new_items = Enum.reduce(instances, items, &Items.delete(&2, &1.box, &1.slot))
    sends = Enum.map(instances, &send_for/1)
    changes = for %Instance{box: @equipment, slot: slot} <- instances, do: {slot, :empty}
    {new_items, sends, changes}
  end

  defp send_for(%Instance{box: @equipment, slot: slot}), do: Items.equip_change(slot, {@equipment, slot}, :empty)
  defp send_for(%Instance{box: box, slot: slot}), do: Items.cell_change({box, slot}, {box, slot}, :empty)

  @doc "Runs a request in the connection process: the timer, the one `Persistence` call, the look."
  @spec perform(request()) :: result()
  def perform({:login, %Zone.Presence{} = p, %Items{} = items, arm?}) do
    if arm?, do: :ok = Clock.send_after(self(), {:timer, :expiry}, @check_ms)
    remove(p, items, :kq, kq(items))
  end

  def perform({:minute, %Zone.Presence{} = p, %Items{} = items}) do
    :ok = Clock.send_after(self(), {:timer, :expiry}, @check_ms)
    remove(p, items, :expired, expired(items, Clock.system_time(:second)))
  end

  defp remove(_p, _items, _kind, []), do: :nothing

  defp remove(p, items, kind, instances) do
    case Persistence.remove_items(items.owner, kind, Enum.map(instances, &Items.stored/1)) do
      :ok -> look(p, items, kind, instances)
      {:error, reason} -> {:failed, kind, items.owner.character_id, reason}
    end
  end

  defp look(p, items, kind, instances) do
    case applied(items, instances) do
      {_items, _sends, []} ->
        {:removed, kind, instances}

      {new_items, _sends, changes} ->
        case Zone.Presence.equip(p, Items.equipment(new_items), changes) do
          :ok -> {:removed, kind, instances}
          {:error, :not_on_map} -> {:removed, kind, instances}
          {:error, :map_lost} = lost -> lost
          {:error, :map_timeout} = timeout -> timeout
        end
    end
  end

  @doc "The answer to the result of a request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler answers them)."
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, :nothing), do: {state, []}

  def result(%Zone.Handler{items: %Items{} = items} = state, {:removed, kind, instances}) do
    {new_items, sends, _changes} = applied(items, instances)
    line = {:log, :debug, "#{done(kind)}: character #{items.owner.character_id}, #{length(instances)} item instances"}
    {%{state | items: new_items}, [line | for(p <- sends, do: {:send, p})]}
  end

  def result(state, {:failed, kind, id, :mismatch}),
    do:
      {state, [{:close, :error, "#{what(kind)} failed: character #{id}, the stored items differ from the item state"}]}

  def result(state, {:failed, kind, id, :database}),
    do: {state, [{:close, :error, "#{what(kind)} failed: character #{id}, database failure"}]}

  defp done(:expired), do: "items expired"
  defp done(:kq), do: "KQ items removed"
  defp what(:expired), do: "item expiry"
  defp what(:kq), do: "KQ item removal"
end
