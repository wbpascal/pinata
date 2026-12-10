defmodule Zone.PickUp do
  @moduledoc """
  Pick-up of a ground item by the Zone connection (flow: `docs/technical/flows/ground-items.md`): the request
  `0x3009` and the answer `0x300A`, with `0x3001` for the cell, `0x1805` for the item and `0x3014` for the other
  players in sight (Z04 §3.3, `capture-validation.md` §19.4, §31.4, §31.5; issue 163, point 6).

  `Zone.PickUp` is a flow module (`Zone.Flow`, tag `:pick_up`, rule: `docs/technical/flow-modules.md`). It owns the
  state field `items` (the picked instance gets its cell after the `Persistence` call). The handle of the request is
  client input: it is only ever a key of the map instance's maps.

  The checks of `0x3009` in the original's order; a refusal is `0x300A {0xFFFF, 0, code, handle}` with one `debug`
  line, the item stays on the ground and nothing else changes:

  | # | Check | Code |
  |---|---|---|
  | 0 | the player is not on the map (the original's first `0x342` condition; its other conditions are not built) | `0x342` |
  | 1 | no object with the handle (the answer carries the requested handle, the client removes its stale drop) | `0x34B` |
  | 2 | the handle of a player or an NPC, or the item is not shown to the player (another dimension) | `0x343` |
  | 3 | farther than 125 units (dist² above 15 625; 125 units exactly is allowed) | `0x344` |
  | 4 | the player has no pick-up right (`Zone.GroundItem.may_pick_up?/2`) | `0x345` |
  | 5 | the item has a `KQItem` row with a limit and the inventory would hold more than the limit (X02-B8 kept: the client shows only "Failed to obtain the item.") | `0x34A` |
  | 6 | no cell for the item (the target rule below) | `0x346` |

  Every code but `0x34B` carries the handle `0xFFFF`. `perform/1` asks the map instance twice: first for the item with
  checks 0 to 4 (`Zone.Presence.ground_item/2`), then, after checks 5 and 6 on the item state, to take it
  (`Zone.Presence.pick_up/3`: the same checks again and the removal). The take is atomic: of two racing players the
  loser gets `0x34B` from it.

  The target: a stackable item goes onto the first instance of the inventory in slot order with the same item ID,
  itself a stack, whose lot plus the picked lot stays within `MaxLot` (and within what the wire field of the class
  holds). Otherwise, and for every other item, the whole item goes into the first empty inventory cell. Never spread
  over stacks (`ShinePlayer_so_ply_PickupItem`).

  The insert is one `Persistence` call (`Persistence.pick_up_item/4`) with the game log row `item_picked_up`: the item
  under its kept key in the cell, or its lot added to the stack (its key ends). The picker gets `0x3001` (the cell),
  `0x300A {item, lot, 0x341, 0xFFFF}` and `0x1805`; every other viewer of the item got `0x3014 {picker, item, lot}`
  and `0x1805` at the take. A failed insert (`:mismatch`, `:database`) closes the connection with one `error` line; the
  item is not put back on the ground and nothing is sent to the picker.

  Not built: the second bind item refusal `0x20D`, the party, raid, dice and quest-only rules, cen on the ground,
  `0x34C`, the columns `MoveSpdRate` and `AbsoluteAttack` of `KQItem.shn`, the `0x1035` behind a pick-up.
  """

  @behaviour Zone.Flow

  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemPickAck
  alias Proto.Packets.ItemPickReq
  alias Zone.Items.Instance

  @type refusal :: :not_on_map | :unknown | :not_pickable | :too_far | :no_right | :limit | :full
  @type target :: {:cell, 0..47} | {:stack, Instance.t()}
  @type request :: {Zone.Presence.t(), Zone.Items.t(), item_handle :: 0..0xFFFF}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:refused, refusal(), character_id :: pos_integer(), item_handle :: 0..0xFFFF}
          | {:picked, Instance.t(), target(), [struct()]}
          | {:failed, character_id :: pos_integer(), key :: pos_integer(), :mismatch | :database}

  @refusals [:not_on_map, :unknown, :not_pickable, :too_far, :no_right, :limit, :full]

  @doc "The request `0x3009` in the world."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        %ItemPickReq{handle: handle}
      ),
      do: {state, [{:perform, {:pick_up, {p, items, handle}}}]}

  @doc "Runs a pick-up request in the connection process: the checks, the take from the map instance, the insert."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({%Zone.Presence{} = p, %Zone.Items{} = items, handle}) do
    with {:ok, {%Zone.GroundItem{instance: picked}, %Zone.Player{map: map}}} <- Zone.Presence.ground_item(p, handle),
         {:ok, {info, _server}} <- item(picked),
         :ok <- limit(items, picked, info),
         {:ok, target} <- target(items, picked, info),
         {:ok, packets} <- Zone.Presence.pick_up(p, handle, picked.key) do
      insert(items, p, picked, target, packets, map)
    else
      {:error, reason} when reason in [:map_lost, :map_timeout] -> {:error, reason}
      {:error, reason} when reason in @refusals -> {:refused, reason, p.character_id, handle}
    end
  end

  # a ground item always comes from a loaded instance, so its item row exists; the refusal keeps a missing one safe
  defp item(%Instance{item_id: item_id}) do
    case GameData.item(item_id) do
      {:ok, _row} = found -> found
      :error -> {:error, :not_pickable}
    end
  end

  defp limit(items, picked, info) do
    case GameData.fetch(GameData.KQItem, info.inx_name) do
      {:ok, %GameData.KQItem{pickup_limit: max}} when max > 0 ->
        held = items |> Zone.Items.instances(9) |> Enum.filter(&(&1.item_id == picked.item_id)) |> Enum.sum_by(& &1.lot)
        if held + picked.lot > max, do: {:error, :limit}, else: :ok

      {:ok, %GameData.KQItem{}} ->
        :ok

      :error ->
        :ok
    end
  end

  defp target(items, picked, info) do
    stack = if Zone.Items.stackable?(picked), do: Enum.find(Zone.Items.instances(items, 9), &fits?(&1, picked, info))

    case {stack, Zone.Items.first_empty(items)} do
      {%Instance{} = held, _empty} -> {:ok, {:stack, held}}
      {nil, {:ok, slot}} -> {:ok, {:cell, slot}}
      {nil, :error} -> {:error, :full}
    end
  end

  defp fits?(%Instance{item_id: id, attr: %ItemAttr.Lot{class: class}} = held, %Instance{item_id: id} = picked, info) do
    {:ok, wire} = ItemAttr.max_wire_lot(class)
    held.lot + picked.lot <= min(info.max_lot, wire)
  end

  defp fits?(%Instance{}, %Instance{}, _info), do: false

  defp insert(items, p, picked, target, packets, map) do
    outcome =
      case target do
        {:cell, slot} ->
          Persistence.pick_up_item(items.owner, Zone.Items.stored(%{picked | box: 9, slot: slot}), :cell, map)

        {:stack, held} ->
          Persistence.pick_up_item(
            items.owner,
            Zone.Items.stored(picked),
            {:stack, Map.take(held, [:key, :box, :slot, :lot])},
            map
          )
      end

    case outcome do
      :ok -> {:picked, picked, target, packets}
      {:error, reason} -> {:failed, p.character_id, picked.key, reason}
    end
  end

  @doc """
  The answer to the result of a pick-up request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler
  answers both). The log line comes before the send it belongs to.
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:refused, reason, id, handle}) do
    {code, text} = refusal(reason)
    shown = if reason == :unknown, do: handle, else: 0xFFFF

    {state,
     [
       {:log, :debug, "item pick-up refused (0x#{Integer.to_string(code, 16)}): character #{id}: #{text}"},
       {:send, %ItemPickAck{item_id: 0xFFFF, lot: 0, error: code, handle: shown}}
     ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:picked, picked, {:cell, slot}, packets}) do
    new = %{picked | box: 9, slot: slot}
    state = %{state | items: Zone.Items.put(items, new)}
    {state, [{:send, Zone.Items.cell_change({9, slot}, {9, slot}, new)}, picked_ack(picked)] ++ sends(packets)}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:picked, picked, {:stack, held}, packets}) do
    grown = Zone.Items.with_lot(held, held.lot + picked.lot)
    state = %{state | items: Zone.Items.put(items, grown)}

    {state,
     [{:send, Zone.Items.cell_change({9, held.slot}, {9, held.slot}, grown)}, picked_ack(picked)] ++ sends(packets)}
  end

  def result(state, {:failed, id, key, reason}),
    do: {state, [{:close, :error, "item pick-up failed: character #{id}, item key #{key}: #{failure(reason)}"}]}

  defp picked_ack(picked),
    do: {:send, %ItemPickAck{item_id: picked.item_id, lot: picked.lot, error: 0x341, handle: 0xFFFF}}

  defp sends(packets), do: for(packet <- packets, do: {:send, packet})

  defp refusal(:not_on_map), do: {0x342, "not on the map"}
  defp refusal(:unknown), do: {0x34B, "no such ground item"}
  defp refusal(:not_pickable), do: {0x343, "another dimension or not a ground item"}
  defp refusal(:too_far), do: {0x344, "farther than 125 units"}
  defp refusal(:no_right), do: {0x345, "no pick-up right"}
  defp refusal(:limit), do: {0x34A, "over the pick-up limit of the item"}
  defp refusal(:full), do: {0x346, "inventory full"}

  defp failure(:mismatch), do: "the stored item differs"
  defp failure(:database), do: "database failure"
end
