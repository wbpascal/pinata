defmodule Zone.NpcMenu do
  @moduledoc """
  The NPC menu and the open NPC of a Zone connection (flow: `docs/technical/flows/npc-menu.md`): the click `0x200A`,
  the answer `0x201D` to the NPC menu `0x201C` and the end of trade `0x200B` (Z02 §6.2 to §6.5:
  `InteractWithNPC` @ FUN_004c4660, the `0x201D` handler @ FUN_004c4910, `sp_EndOfTrade` @ FUN_004c25b0,
  `NPCRole_Merchant::nrb_Role` @ FUN_004c3c00).

  `Zone.NpcMenu` is a flow module (`Zone.Flow`, tag `:npc`, rule: `docs/technical/flow-modules.md`). It owns the
  state field `npc` of `Zone.Handler`: `:none`, `{:asked, npc, at}` (the NPC menu `0x201C` was sent, the answer is
  pending) or `{:open, open}` (the open NPC: handle, mob name, role and the player's position at opening). A Gate
  click is handed to `Zone.Link.click/3`, which sets the field `menu`.

  A click counts only on a shown NPC within 1,000 units of the player (`Zone.Presence.npc/2`); else nothing is sent.
  An NPC row with `NPCMenu` other than 0 answers `0x201C {mob id}`, whatever its role, and the role runs when the
  client answers `0x201D {1}` within 1,000 units of where the menu opened; with `NPCMenu` 0 the role runs at once.
  Any other answer byte is ignored and the menu stays pending; a new click replaces a pending menu, as in the
  original.

  | Row | Role |
  |---|---|
  | `Merchant` `Item`, `WeaponTitle` with a shop list | the open NPC, `0x3C0B` (`Zone.Shop`) |
  | `Merchant` `Weapon` with a shop list | the open NPC, `0x3C09` |
  | `Merchant` `Skill` with a shop list | the open NPC, `0x3C0A` |
  | a merchant of these kinds without a shop list | nothing; `debug` line |
  | `Merchant` `SoulStone` | the soul stone window `0x3C05`, the open NPC (`Zone.SoulStone.click/3`) |
  | `StoreManager` | the account storage `0x3C08` x 4, the open NPC (`Zone.Storage.click/3`) |
  | `Gate` | the gate menu `0x3C01` (`Zone.Link.click/3`) |
  | `QuestNpc`, `Guard` | nothing |
  | every other row (`Merchant Guild`, `NPCMenu …`, `ClientMenu`, `IDGate`, `ModeIDGate`, `RandomGate`) | nothing; `debug` line |

  The open NPC is cleared by `0x200B`, by a map change (`Zone.Link`), and when the player is found farther than
  1,000 units from where it opened: checked on every move or stop packet while an NPC is asked or open (`watch/1`)
  and whenever the open NPC is read (the next click, `0x201D`, `open_in_range/2`). There is no timer. A later flow
  passes `state.npc` in its request and calls `open_in_range/2` with the live player in its `perform/1`; the first
  is the shop (`Zone.ShopTrade`). A map instance
  found dead is `{:error, :map_lost}`, one that does not answer in 5 s `{:error, :map_timeout}`; the handler answers
  both.

  P02-B31 fixed: a click while an NPC is open and in range is ignored (the same NPC, another NPC, an unknown handle);
  nothing is sent and the open NPC stays (capture-validation §20.2); this holds for the soul stone window too. The original switched to the second NPC without
  telling the client, and every buy-back was then refused without a message.

  The `debug` lines: `NPC click dropped: NPC <mob name> is open`, `NPC click dropped: role <role> <argument> is not
  built`, `merchant <mob name> on map <map> has no shop list`, `NPC menu answer dropped: no NPC menu is open`,
  `NPC menu answer dropped: too far from where the menu opened`, `open NPC closed: out of range`.

  A flow that opens an NPC itself (the soul stone window, the account storage) sets the open NPC with `opened/4`.
  Wherever the open NPC is cleared or replaced on a connection that stays open, `closed/1` does it: it also drops
  the account storage of the item state (`Zone.Items.close_storage/1`).

  The shop window of an `Item` or `Weapon` merchant is followed by the buy-back list `0x305B` of `Zone.BuyBack`
  when the list is not empty.

  Absent until their issues: the quest dialog
  `0x4401` (milestone 5), script menus `0x2073`.
  """

  @behaviour Zone.Flow

  alias Proto.Packets.ActEndoftradeCmd
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.ActNpcmenuopenAck
  alias Proto.Packets.ActNpcmenuopenReq
  alias Proto.Packets.BriefinfoRegenmobCmd

  @type role :: {:merchant, Zone.Shop.kind()} | :soul_stone | :storage
  @type open :: %{handle: 0..0xFFFF, mob_name: binary(), role: role(), at: Zone.Grid.point()}
  @type t :: {:asked, Zone.Npc.t(), at :: Zone.Grid.point()} | {:open, open()}
  @type request ::
          {:click, Zone.Presence.t(), npc_handle :: non_neg_integer(), :none | t()}
          | {:answer, Zone.Presence.t(), Zone.Npc.t(), at :: Zone.Grid.point()}
          | {:range, Zone.Presence.t(), t()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | :no_npc
          | {:ignored, mob_name :: binary()}
          | {:clicked, Zone.Npc.t(), Zone.Grid.point()}
          | {:answered, Zone.Npc.t(), Zone.Grid.point()}
          | :too_far
          | :in_range
          | :out_of_range

  # an NPC counts within 1000 units: dist² ≤ 1 000 000 (Z02 §6.2)
  @reach2 1_000_000

  @doc "The check of a click, an NPC menu answer or an end of trade in the world."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p} = state, %ActNpcclickCmd{npc_handle: h}),
    do: {state, [ask({:click, p, h, state.npc})]}

  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, npc: {:asked, npc, at}} = state,
        %ActNpcmenuopenAck{ack: 1}
      ),
      do: {state, [ask({:answer, p, npc, at})]}

  def packet(%Zone.Handler{step: :in_world} = state, %ActNpcmenuopenAck{ack: 1}),
    do: {state, [{:log, :debug, "NPC menu answer dropped: no NPC menu is open"}]}

  # any other answer byte: the menu stays pending
  def packet(%Zone.Handler{step: :in_world} = state, %ActNpcmenuopenAck{}), do: {state, []}

  def packet(%Zone.Handler{step: :in_world} = state, %ActEndoftradeCmd{}), do: {closed(state), []}

  @doc """
  The range check of an asked or open NPC that the handler adds to a move or stop packet: no effect when there is
  none.
  """
  @spec watch(Zone.Handler.t()) :: Zone.Flow.effects()
  def watch(%Zone.Handler{npc: :none}), do: []
  def watch(%Zone.Handler{presence: %Zone.Presence{} = p, npc: npc}), do: [ask({:range, p, npc})]
  def watch(%Zone.Handler{}), do: []

  defp ask(request), do: {:perform, {:npc, request}}

  @doc "Runs an NPC request in the connection process."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:click, %Zone.Presence{} = p, h, {:open, open}}) do
    case Zone.Presence.current(p) do
      {:ok, live} ->
        case open_in_range({:open, open}, live) do
          {:ok, _open} -> {:ignored, open.mob_name}
          :error -> click(p, h)
        end

      {:error, :not_on_map} ->
        click(p, h)

      {:error, :map_lost} = lost ->
        lost

      {:error, :map_timeout} = timeout ->
        timeout
    end
  end

  def perform({:click, %Zone.Presence{} = p, h, _asked_or_none}), do: click(p, h)

  def perform({:answer, %Zone.Presence{} = p, npc, at}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{x: x, y: y}} -> if dist2({x, y}, at) <= @reach2, do: {:answered, npc, {x, y}}, else: :too_far
      {:error, :not_on_map} -> :too_far
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  def perform({:range, %Zone.Presence{} = p, npc_state}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{x: x, y: y}} ->
        if dist2({x, y}, at(npc_state)) <= @reach2, do: :in_range, else: :out_of_range

      {:error, :not_on_map} ->
        :out_of_range

      {:error, :map_lost} = lost ->
        lost

      {:error, :map_timeout} = timeout ->
        timeout
    end
  end

  defp click(p, h) do
    case Zone.Presence.npc(p, h) do
      # an NPC shown to nobody cannot be clicked by an unmodified client
      {:ok, {%Zone.Npc{brief: :none}, _point}} -> :no_npc
      {:ok, {npc, point}} -> {:clicked, npc, point}
      {:error, :no_npc} -> :no_npc
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  @doc """
  The answer to the result of an NPC request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler
  answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  # an open NPC that is still set here was out of range in perform/1
  def result(%Zone.Handler{npc: {:open, _open}} = state, :no_npc), do: {closed(state), []}
  def result(state, :no_npc), do: {state, []}

  def result(state, {:ignored, mob_name}),
    do: {state, [{:log, :debug, "NPC click dropped: NPC #{mob_name} is open"}]}

  def result(state, {:clicked, %Zone.Npc{row: %{npc_menu: 0}} = npc, point}), do: role(state, npc, point)

  def result(state, {:clicked, %Zone.Npc{brief: %BriefinfoRegenmobCmd{mob_id: id}} = npc, point}),
    do: {%{closed(state) | npc: {:asked, npc, point}}, [{:send, %ActNpcmenuopenReq{mob_id: id}}]}

  def result(state, {:answered, npc, point}), do: role(state, npc, point)

  def result(state, :too_far),
    do: {closed(state), [{:log, :debug, "NPC menu answer dropped: too far from where the menu opened"}]}

  def result(state, :in_range), do: {state, []}
  def result(state, :out_of_range), do: {closed(state), [{:log, :debug, "open NPC closed: out of range"}]}

  @doc "The open NPC, when the live player stands within 1,000 units of where it opened."
  @spec open_in_range(:none | t(), Zone.Player.t()) :: {:ok, open()} | :error
  def open_in_range({:open, open}, %Zone.Player{x: x, y: y}) do
    if dist2({x, y}, open.at) <= @reach2, do: {:ok, open}, else: :error
  end

  def open_in_range(_none_or_asked, %Zone.Player{}), do: :error

  @doc "The state with `npc` as the open NPC of `role`, opened with the player at `point`."
  @spec opened(Zone.Handler.t(), Zone.Npc.t(), role(), Zone.Grid.point()) :: Zone.Handler.t()
  def opened(%Zone.Handler{} = state, %Zone.Npc{row: row} = npc, role, point),
    do: %{state | npc: {:open, %{handle: npc.handle, mob_name: row.mob_name, role: role, at: point}}}

  @doc """
  The state without an asked or open NPC and, when the connection has an item state, without the account storage
  (`Zone.Items.close_storage/1`). Every place that clears or replaces the NPC of a connection that stays open uses it.
  """
  @spec closed(Zone.Handler.t()) :: Zone.Handler.t()
  def closed(%Zone.Handler{items: %Zone.Items{} = items} = state),
    do: %{state | npc: :none, items: Zone.Items.close_storage(items)}

  def closed(%Zone.Handler{} = state), do: %{state | npc: :none}

  # The role of the NPC row; it replaces whatever NPC was asked or open.
  defp role(state, %Zone.Npc{row: row} = npc, point) do
    state = closed(state)

    case Zone.Shop.kind(row) do
      {:ok, kind} -> merchant(state, npc, kind, point)
      :error -> other(state, npc, point)
    end
  end

  defp merchant(state, %Zone.Npc{row: row} = npc, kind, point) do
    case Zone.Shop.goods(row.mob_name) do
      {:ok, goods} ->
        state = opened(state, npc, {:merchant, kind}, point)
        {state, [{:send, Zone.Shop.window(kind, npc.handle, goods)}] ++ Zone.BuyBack.opened(state, kind)}

      :error ->
        {state, [{:log, :debug, "merchant #{row.mob_name} on map #{row.map} has no shop list"}]}
    end
  end

  # role and argument are text of a data table, not a closed set: the last clause is a catch-all on purpose
  defp other(state, %Zone.Npc{row: %{role: "Gate"}} = npc, point), do: Zone.Link.click(state, npc, point)
  defp other(state, %Zone.Npc{row: %{role: role}}, _point) when role in ["QuestNpc", "Guard"], do: {state, []}

  defp other(state, %Zone.Npc{row: %{role: "Merchant", role_arg: "SoulStone"}} = npc, point),
    do: Zone.SoulStone.click(state, npc, point)

  defp other(state, %Zone.Npc{row: %{role: "StoreManager"}} = npc, point), do: Zone.Storage.click(state, npc, point)

  defp other(state, %Zone.Npc{row: row}, _point),
    do: {state, [{:log, :debug, "NPC click dropped: role #{row.role} #{row.role_arg} is not built"}]}

  defp at({:asked, _npc, at}), do: at
  defp at({:open, open}), do: open.at

  defp dist2({ax, ay}, {bx, by}), do: (ax - bx) * (ax - bx) + (ay - by) * (ay - by)
end
