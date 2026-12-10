defmodule Zone.ItemMove do
  @moduledoc """
  The item moves inside the inventory (box 9) of a Zone connection (flow: `docs/technical/flows/item-move.md`):
  `0x300B NC_ITEM_RELOC_REQ {from, to}` and `0x300D NC_ITEM_SPLIT_REQ {from, to, lot}` (Z04 §4.1, §4.2:
  `sp_ItemReloc` @ FUN_00536780, `sp_NC_ITEM_SPLIT_REQ` @ FUN_00539a40; capture-validation §19.3, §26.2; issue 161).

  `Zone.ItemMove` is a flow module (`Zone.Flow`, tag `:item_move`, rule: `docs/technical/flow-modules.md`). It owns
  the state field `items` of `Zone.Handler` (`Zone.Items`): `packet/2` checks the request against it and chooses the
  operation, `perform/1` makes the one `Persistence` call of the operation (one transaction), `result/2` replaces
  the item state and sends the two `0x3001` and the answer. A location is `box <<< 10 ||| slot`.

  `0x300B` becomes one of four operations, chosen in this order (`operation/3`, `choose/5`; `MaxLot` is the smaller
  of `ItemInfo.MaxLot` and the largest lot the wire field holds):

  | Cells | Operation | Game log |
  |---|---|---|
  | the target is empty | move | none |
  | other item, or not a stack | exchange | none |
  | the same stack, the sum fits `MaxLot` | merge | `item_merged` |
  | the same stack, the target at or over `MaxLot` | exchange | none |
  | the same stack, the sum over `MaxLot` | split-and-merge of `MaxLot - target lot` | `item_lot_moved` |

  When the target may not move back, a full target refuses (`0x24A`) and a split-and-merge becomes the move of the
  whole source to the first empty cell (`0x20A` when there is none); no client reaches these yet (below). `0x300D`
  splits `lot` off a stack into an empty cell (`item_split`). Success sends `0x3001` of the source cell, `0x3001` of
  the target cell (the split's source names itself as the other cell), then `0x300C {0x241}` (split:
  `0x300E {0x441}`). `from == to` of `0x300B` answers `0x300C {0x241}` and nothing else. Stacks over `MaxLot` are
  never clamped.

  Refusals, checked in this order; each writes one `debug` line and keeps the connection open:

  | Reason | `0x300B` | `0x300D` |
  |---|---|---|
  | not in the world (step `:loading`) | `0x242` | `0x442` |
  | split: `from == to` | – | `0x445` |
  | a box 6 (account storage, not built) | `0x246` | `0x246` |
  | a box other than 9 | `0x243` | `0x44C` |
  | source slot ≥ 192 or target slot ≥ 48 | `0x244` | `0x445` |
  | an item that may not move; an unknown or unreadable occupant | `0x24A` | `0x300C {0x24A}`, `0x300E {0x442}` |
  | an exchange of two items from source slot ≥ 48 | `0x244` | – |
  | empty source | `0x245` | `0x448` |
  | split: occupied target | – | `0x446` |
  | split: not a stack, lot 0, lot ≥ the stack | – | `0x442` |
  | no empty cell for the fallback move | `0x20A` | – |

  Decisions: 48 usable cells and 192 readable (`ib_BagSizeInput` @ FUN_00643030, `ib_BagSizeOutput`
  @ FUN_00643060; no extra pages yet). An item may move inside the inventory when its `BT_Inx` row exists
  (`IA_CanInvenReloc` @ FUN_00632280); a dangling one refuses (issue 160, point 6), and the split refuses with
  `0x300C {0x24A}` and then `0x300E {0x442}` (Z04-B3 fixed). The account storage answers `0x246` until issue 200.
  The only state outside the original's modes is `:loading`; there is no dead state yet. A failed `Persistence` call
  closes the connection with one `error` line (`item move failed: character <id>, …`); nothing is sent then.
  """

  @behaviour Zone.Flow

  import Bitwise

  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemRelocAck
  alias Proto.Packets.ItemRelocReq
  alias Proto.Packets.ItemSplitAck
  alias Proto.Packets.ItemSplitReq
  alias Zone.Items
  alias Zone.Items.Instance

  @inventory 9
  @storage 6
  @usable 48
  @size 192

  @type reloc ::
          {:move, Instance.t(), Items.cell()}
          | {:merge, source :: Instance.t(), target :: Instance.t()}
          | {:exchange, source :: Instance.t(), target :: Instance.t()}
          | {:lot_move, source :: Instance.t(), target :: Instance.t(), lot :: pos_integer()}
  @type operation :: reloc() | {:split, source :: Instance.t(), Items.cell(), lot :: pos_integer()}
  @type reason :: :storage_closed | :box | :slot | :empty | :not_movable | :full
  @type request :: {Items.owner(), operation()}
  @type result ::
          {:moved, Instance.t(), Items.cell()}
          | {:merged, Instance.t(), Instance.t()}
          | {:exchanged, Instance.t(), Instance.t()}
          | {:lot_moved, Instance.t(), Instance.t(), pos_integer()}
          | {:split, Instance.t(), Items.cell(), pos_integer(), new_key :: pos_integer()}
          | {:failed, character_id :: pos_integer(), :mismatch | :database}

  @doc "The check of a `0x300B` or `0x300D` against the item state; the handler lets through `:loading` and `:in_world`."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{step: :loading, items: %Items{}} = state, %ItemRelocReq{}),
    do: {state, refuse_reloc(state, :not_in_world)}

  def packet(%Zone.Handler{items: %Items{}} = state, %ItemRelocReq{from: from, to: from}),
    do: {state, [{:send, %ItemRelocAck{error: 0x241}}]}

  def packet(%Zone.Handler{step: :in_world, items: %Items{} = items} = state, %ItemRelocReq{from: from, to: to}) do
    case operation(items, cell(from), cell(to)) do
      {:ok, op} -> {state, [{:perform, {:item_move, {items.owner, op}}}]}
      {:error, reason} -> {state, refuse_reloc(state, reason)}
    end
  end

  def packet(%Zone.Handler{step: :loading, items: %Items{}} = state, %ItemSplitReq{}),
    do: {state, refuse_split(state, :not_in_world, text(:not_in_world))}

  def packet(%Zone.Handler{items: %Items{}} = state, %ItemSplitReq{from: from, to: from}),
    do: {state, refuse_split(state, :slot, "source and target are the same slot")}

  def packet(%Zone.Handler{step: :in_world, items: %Items{} = items} = state, %ItemSplitReq{} = req) do
    case split(items, cell(req.from), cell(req.to), req.lot) do
      {:ok, op} -> {state, [{:perform, {:item_move, {items.owner, op}}}]}
      {:error, reason, text} -> {state, refuse_split(state, reason, text)}
    end
  end

  defp cell(location), do: {location >>> 10, location &&& 0x3FF}

  @doc """
  The operation of a `0x300B` from one cell to another (`from != to`) of the item state, or the reason of its
  refusal. Pure; the auto-arrange `Zone.Arrange` reuses it.
  """
  @spec operation(Items.t(), {non_neg_integer(), non_neg_integer()}, {non_neg_integer(), non_neg_integer()}) ::
          {:ok, reloc()} | {:error, reason()}
  def operation(%Items{} = items, {from_box, from_slot}, {to_box, to_slot}) do
    with :ok <- box(from_box),
         :ok <- box(to_box),
         :ok <- slots(from_slot, to_slot) do
      source = Items.fetch(items, @inventory, from_slot)
      occupants(items, source, Items.fetch(items, @inventory, to_slot), from_slot, to_slot)
    end
  end

  defp box(@storage), do: {:error, :storage_closed}
  defp box(@inventory), do: :ok
  defp box(_box), do: {:error, :box}

  defp slots(from_slot, to_slot) when from_slot < @size and to_slot < @usable, do: :ok
  defp slots(_from_slot, _to_slot), do: {:error, :slot}

  # Checks 6 to 16 of the operation (moduledoc), on the occupants of the source and the target cell.
  defp occupants(items, source, target, from_slot, to_slot) do
    with :ok <- source_movable(source),
         :ok <- target_movable(source, target),
         :ok <- exchange_slot(source, target, from_slot) do
      choose_operation(items, source, target, to_slot)
    end
  end

  defp source_movable({:ok, %Instance{item_id: id}}), do: if(movable?(id), do: :ok, else: {:error, :not_movable})
  defp source_movable({:error, :empty}), do: :ok
  defp source_movable({:error, :unknown}), do: {:error, :not_movable}
  defp source_movable({:error, :invalid}), do: {:error, :not_movable}

  defp target_movable(_source, {:error, :empty}), do: :ok
  defp target_movable(_source, {:error, :unknown}), do: {:error, :not_movable}
  defp target_movable(_source, {:error, :invalid}), do: {:error, :not_movable}

  defp target_movable(source, {:ok, %Instance{} = b}) do
    cond do
      movable?(b.item_id) -> :ok
      Items.stackable?(b) and same_item?(source, b) -> :ok
      true -> {:error, :not_movable}
    end
  end

  # an exchange of two different items needs a source cell the target may go to (sp_ItemReloc: 0x244)
  defp exchange_slot(source, {:ok, %Instance{} = b}, from_slot) when from_slot >= @usable,
    do: if(same_item?(source, b), do: :ok, else: {:error, :slot})

  defp exchange_slot(_source, _target, _from_slot), do: :ok

  defp same_item?({:ok, %Instance{item_id: id}}, %Instance{item_id: id}), do: true
  defp same_item?(_source, %Instance{}), do: false

  defp choose_operation(_items, {:error, :empty}, _target, _to_slot), do: {:error, :empty}
  defp choose_operation(_items, {:ok, a}, {:error, :empty}, to_slot), do: {:ok, {:move, a, {@inventory, to_slot}}}

  defp choose_operation(items, {:ok, %Instance{} = a}, {:ok, %Instance{} = b}, _to_slot) do
    if a.item_id != b.item_id or not Items.stackable?(a) do
      {:ok, {:exchange, a, b}}
    else
      choose(a, b, max_lot(a), movable?(b.item_id), Items.first_empty(items, @inventory, @usable))
    end
  end

  @doc """
  The operation of a `0x300B` of a stack onto a stack of the same item: `max` is its `MaxLot`, `back?` whether the
  target may move to the source cell, `first_empty` the first empty cell of the inventory. Merge when the sum fits;
  a target at or over `max` is exchanged (`{:error, :not_movable}` without `back?`); otherwise `max - target lot`
  moves onto the target, or, without `back?`, the whole source moves to the first empty cell
  (`{:error, :full}` without one).
  """
  @spec choose(Instance.t(), Instance.t(), integer(), boolean(), {:ok, non_neg_integer()} | :error) ::
          {:ok, reloc()} | {:error, :not_movable | :full}
  def choose(%Instance{lot: la} = a, %Instance{lot: lb} = b, max, back?, first_empty) do
    cond do
      la + lb <= max -> {:ok, {:merge, a, b}}
      lb >= max and back? -> {:ok, {:exchange, a, b}}
      lb >= max -> {:error, :not_movable}
      back? -> {:ok, {:lot_move, a, b, max - lb}}
      true -> fallback(a, first_empty)
    end
  end

  defp fallback(a, {:ok, slot}), do: {:ok, {:move, a, {@inventory, slot}}}
  defp fallback(_a, :error), do: {:error, :full}

  @doc "The `MaxLot` of a stackable instance: that of `ItemInfo`, but never more than the wire field of the class holds."
  @spec max_lot(Instance.t()) :: integer()
  def max_lot(%Instance{item_id: id, attr: %ItemAttr.Lot{class: class}}) do
    {:ok, {info, _server}} = GameData.item(id)
    {:ok, wire} = ItemAttr.max_wire_lot(class)
    min(info.max_lot, wire)
  end

  # IA_CanInvenReloc @ FUN_00632280: inside the inventory every item with a belong row may move.
  defp movable?(item_id) do
    with {:ok, {info, _server}} <- GameData.item(item_id),
         {:ok, _row} <- GameData.follow(info, :bt_inx) do
      true
    else
      :error -> false
    end
  end

  # The checks of a 0x300D after the step and `from != to`, in the order of the moduledoc.
  defp split(items, {from_box, from_slot}, {to_box, to_slot}, lot) do
    with :ok <- box(from_box),
         :ok <- box(to_box),
         :ok <- slots(from_slot, to_slot),
         {:ok, source} <- split_source(Items.fetch(items, @inventory, from_slot)),
         :ok <- split_target(Items.fetch(items, @inventory, to_slot)),
         :ok <- if(movable?(source.item_id), do: :ok, else: {:error, :not_movable}),
         :ok <- split_lot(source, lot) do
      {:ok, {:split, source, {@inventory, to_slot}, lot}}
    else
      {:error, :lot, text} -> {:error, :lot, text}
      {:error, reason} -> {:error, reason, text(reason)}
    end
  end

  defp split_source({:ok, %Instance{} = source}), do: {:ok, source}
  defp split_source({:error, :empty}), do: {:error, :empty}
  defp split_source({:error, :unknown}), do: {:error, :empty}
  defp split_source({:error, :invalid}), do: {:error, :empty}

  defp split_target({:error, :empty}), do: :ok
  defp split_target({:ok, %Instance{}}), do: {:error, :occupied}
  defp split_target({:error, :unknown}), do: {:error, :occupied}
  defp split_target({:error, :invalid}), do: {:error, :occupied}

  defp split_lot(%Instance{lot: stack} = source, lot) do
    if Items.stackable?(source) and lot > 0 and lot < stack, do: :ok, else: {:error, :lot, "lot #{lot} of #{stack}"}
  end

  defp refuse_reloc(%Zone.Handler{items: %Items{owner: owner}}, reason) do
    [{:log, :debug, "item move refused: character #{owner.character_id}, #{text(reason)}"}] ++
      [{:send, %ItemRelocAck{error: reloc_code(reason)}}]
  end

  defp refuse_split(%Zone.Handler{items: %Items{owner: owner}}, reason, text) do
    [{:log, :debug, "item split refused: character #{owner.character_id}, #{text}"} | split_sends(reason)]
  end

  defp reloc_code(:not_in_world), do: 0x242
  defp reloc_code(:storage_closed), do: 0x246
  defp reloc_code(:box), do: 0x243
  defp reloc_code(:slot), do: 0x244
  defp reloc_code(:empty), do: 0x245
  defp reloc_code(:not_movable), do: 0x24A
  defp reloc_code(:full), do: 0x20A

  defp split_sends(:not_in_world), do: [{:send, %ItemSplitAck{error: 0x442}}]
  defp split_sends(:storage_closed), do: [{:send, %ItemSplitAck{error: 0x246}}]
  defp split_sends(:box), do: [{:send, %ItemSplitAck{error: 0x44C}}]
  defp split_sends(:slot), do: [{:send, %ItemSplitAck{error: 0x445}}]
  defp split_sends(:empty), do: [{:send, %ItemSplitAck{error: 0x448}}]
  defp split_sends(:occupied), do: [{:send, %ItemSplitAck{error: 0x446}}]

  # Z04-B3 fixed: the original answered only the 0x300C and left the client waiting for its split answer.
  defp split_sends(:not_movable),
    do: [{:send, %ItemRelocAck{error: 0x24A}}, {:send, %ItemSplitAck{error: 0x442}}]

  defp split_sends(:lot), do: [{:send, %ItemSplitAck{error: 0x442}}]

  @doc "The `0x300C` code and the log text of a refused `0x300B`."
  @spec refusal(reason()) :: {code :: 0x20A..0x24A, text :: String.t()}
  def refusal(reason), do: {reloc_code(reason), text(reason)}

  defp text(:not_in_world), do: "not in the world"
  defp text(:storage_closed), do: "the account storage is not open"
  defp text(:box), do: "not a box of a move"
  defp text(:slot), do: "slot out of range"
  defp text(:empty), do: "no item in the source slot"
  defp text(:occupied), do: "the target slot is occupied"
  defp text(:not_movable), do: "the item may not move"
  defp text(:full), do: "no empty slot"

  @doc "Runs the operation of an item move: one `Persistence` call, one transaction."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({owner, {:move, s, to}}),
    do: done(owner, Persistence.move_item(owner, held(s), to), {:moved, s, to})

  def perform({owner, {:merge, s, t}}),
    do: done(owner, Persistence.merge_items(owner, held(s), held(t), s.item_id), {:merged, s, t})

  def perform({owner, {:exchange, s, t}}),
    do: done(owner, Persistence.exchange_items(owner, held(s), held(t)), {:exchanged, s, t})

  def perform({owner, {:lot_move, s, t, n}}),
    do: done(owner, Persistence.move_item_lot(owner, held(s), held(t), s.item_id, n), {:lot_moved, s, t, n})

  def perform({owner, {:split, s, to, n}}) do
    case Persistence.split_item(owner, held(s), to, s.item_id, n) do
      {:ok, key} -> {:split, s, to, n, key}
      {:error, reason} -> {:failed, owner.character_id, reason}
    end
  end

  defp done(_owner, :ok, result), do: result
  defp done(owner, {:error, reason}, _result), do: {:failed, owner.character_id, reason}

  defp held(%Instance{} = instance), do: Map.take(instance, [:key, :box, :slot, :lot])

  @doc "The new item state and the packets of a performed item move, or the close of a failed one."
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(%Zone.Handler{items: %Items{} = items} = state, {:moved, s, to}), do: changed(state, items, {:move, s, to})
  def result(%Zone.Handler{items: %Items{} = items} = state, {:merged, s, t}), do: changed(state, items, {:merge, s, t})

  def result(%Zone.Handler{items: %Items{} = items} = state, {:exchanged, s, t}),
    do: changed(state, items, {:exchange, s, t})

  def result(%Zone.Handler{items: %Items{} = items} = state, {:lot_moved, s, t, n}),
    do: changed(state, items, {:lot_move, s, t, n})

  def result(%Zone.Handler{items: %Items{} = items} = state, {:split, s, {box, slot} = to, n, key}) do
    from = {s.box, s.slot}
    rest = Items.with_lot(s, s.lot - n)
    new = Items.with_lot(%{s | key: key, box: box, slot: slot, upgrade: 0, expires_at: nil}, n)
    items = items |> Items.put(rest) |> Items.put(new)
    {%{state | items: items}, sends([Items.cell_change(from, from, rest), Items.cell_change(to, from, new)], :split)}
  end

  def result(state, {:failed, id, :mismatch}),
    do: {state, [{:close, :error, "item move failed: character #{id}, the stored items differ from the item state"}]}

  def result(state, {:failed, id, :database}),
    do: {state, [{:close, :error, "item move failed: character #{id}, database failure"}]}

  defp changed(state, items, reloc) do
    {items, changes} = change(items, reloc)
    {%{state | items: items}, sends(changes, :reloc)}
  end

  @doc "The item state after a written reloc and its two `0x3001`: the source cell first, then the target cell."
  @spec change(Items.t(), reloc()) :: {Items.t(), [Proto.Packets.ItemCellchangeCmd.t()]}
  def change(%Items{} = items, {:move, s, {box, slot} = to}) do
    from = {s.box, s.slot}
    moved = %{s | box: box, slot: slot}
    items = items |> Items.delete(s.box, s.slot) |> Items.put(moved)
    {items, [Items.cell_change(from, to, :empty), Items.cell_change(to, from, moved)]}
  end

  def change(%Items{} = items, {:merge, s, t}) do
    {from, to} = {{s.box, s.slot}, {t.box, t.slot}}
    merged = Items.with_lot(t, s.lot + t.lot)
    items = items |> Items.delete(s.box, s.slot) |> Items.put(merged)
    {items, [Items.cell_change(from, to, :empty), Items.cell_change(to, from, merged)]}
  end

  def change(%Items{} = items, {:exchange, s, t}) do
    {from, to} = {{s.box, s.slot}, {t.box, t.slot}}
    {s2, t2} = {%{s | box: t.box, slot: t.slot}, %{t | box: s.box, slot: s.slot}}
    items = items |> Items.put(s2) |> Items.put(t2)
    {items, [Items.cell_change(from, to, t2), Items.cell_change(to, from, s2)]}
  end

  def change(%Items{} = items, {:lot_move, s, t, n}) do
    {from, to} = {{s.box, s.slot}, {t.box, t.slot}}
    {s2, t2} = {Items.with_lot(s, s.lot - n), Items.with_lot(t, t.lot + n)}
    items = items |> Items.put(s2) |> Items.put(t2)
    {items, [Items.cell_change(from, to, s2), Items.cell_change(to, from, t2)]}
  end

  defp sends(changes, :reloc), do: for(c <- changes, do: {:send, c}) ++ [{:send, %ItemRelocAck{error: 0x241}}]
  defp sends(changes, :split), do: for(c <- changes, do: {:send, c}) ++ [{:send, %ItemSplitAck{error: 0x441}}]
end
