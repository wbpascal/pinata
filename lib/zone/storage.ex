defmodule Zone.Storage do
  @moduledoc """
  The account storage of a Zone connection (flow: `docs/technical/flows/storage.md`): opening it at a storage keeper
  (NPC role `StoreManager`), the four pages `0x3C08`, and the deposit `0x301C` and withdrawal `0x301E` of cen
  (Z02 §6.1, §6.5; Z04 §1.1, §7; capture-validation §8.1, §20.1, §26.6, §29.3, §29.4). The moves of items
  between the inventory and the storage are `Zone.ItemMove` (box 6).

  `Zone.Storage` is a flow module (`Zone.Flow`, tag `:storage`, rule: `docs/technical/flow-modules.md`). It changes
  the state field `items` (`Zone.Items`: the cells of box 6, `storage_cen`, `cen`) and sets `npc` only through
  `Zone.NpcMenu.opened/4`, `Zone.NpcMenu.closed/1` and `Zone.NpcMenu.result/2`. The storage is open exactly while the
  open NPC is a storage keeper (role `:storage`); every operation checks that and the 1,000 units itself. `0x304D` is
  accepted and does nothing (`Zone.Handler`).

  Opening: `Zone.NpcMenu` hands the click on a `StoreManager` row to `click/3`. `perform/1` reads the cen and box 6
  of the account in one `Persistence.load_account_storage/2` call; `result/2` keeps both in the item state, makes the
  NPC the open NPC and sends four `0x3C08` in page order 0 to 3. A failed read opens nothing, clears the open NPC and
  writes one `error` line (`account storage not opened: account <id>, database failure`). Items of the storage that
  cannot be shown (unknown item, unreadable attributes) keep their cell, are not sent, and each kind writes one
  `warning` line at opening.

  Deposit and withdrawal: the amount is clamped to what the giving side holds and to the room of the receiving side
  (`9,223,372,036,854,775,807`, `decide/4`). Success sends `0x1033 {cen}`, then `0x301D` / `0x301F {storage balance,
  0xF80}`; `Persistence.move_storage_cen/3` writes both balances and the game log row in one transaction. Refusals
  answer the full layout with the held balance (Z04-B8 fixed; the original sent a short packet), write one `debug`
  line and keep the connection open:

  | Code | Reason |
  |---|---|
  | `0xF82` | the storage is not open (balance 0: the connection holds none), or the player is out of range (the open NPC is cleared) |
  | `0xF83` | nothing to move (amount 0, or the clamp leaves 0) |
  | `0xF88` | database failure: one `error` line, nothing changed |

  Stored values that differ from the item state close the connection with an `error` line (ADR 0015).

  Differences from the original: Z04-B8 fixed; the byte behind the items of a `0x3C08` is 0 (P02-B17); the pages come
  in the order 0 to 3; `0xF81` (dead) is not built, there is no dead state yet; there is no check for a second bind
  item; the range is checked per operation; the success packets stand in the captured order (`0x1033` first).
  """

  @behaviour Zone.Flow

  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemDepositAck
  alias Proto.Packets.ItemDepositReq
  alias Proto.Packets.ItemWithdrawAck
  alias Proto.Packets.ItemWithdrawReq

  @done 0xF80
  @refused 0xF82
  @nothing 0xF83
  @failed 0xF88

  @type direction :: :deposit | :withdraw
  @type request ::
          {:open, Zone.Items.owner(), Zone.Npc.t(), Zone.Grid.point()}
          | {:cen, direction(), non_neg_integer(), Zone.Presence.t(), Zone.NpcMenu.t(), Zone.Items.t()}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:opened, Zone.Npc.t(), Zone.Grid.point(), Persistence.account_storage()}
          | {:open_failed, account_id :: pos_integer()}
          | {:moved, direction(), pos_integer()}
          | {:refused, direction(), :nothing | :out_of_range}
          | {:failed, direction(), :mismatch | :database}

  @doc """
  The click on a `StoreManager` NPC, handed over by `Zone.NpcMenu`: the read of the storage; nothing for a connection
  without item state.
  """
  @spec click(Zone.Handler.t(), Zone.Npc.t(), Zone.Grid.point()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def click(%Zone.Handler{items: %Zone.Items{owner: owner}} = state, %Zone.Npc{} = npc, point),
    do: {state, [{:perform, {:storage, {:open, owner, npc, point}}}]}

  def click(%Zone.Handler{} = state, %Zone.Npc{}, _point), do: {state, []}

  @doc "The check of a `0x301C` or `0x301E` in the world (presence and item state present)."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(
        %Zone.Handler{
          presence: %Zone.Presence{} = p,
          npc: {:open, %{role: :storage}} = npc,
          items: %Zone.Items{storage_cen: storage_cen} = items
        } = state,
        %module{cen: amount}
      )
      when module in [ItemDepositReq, ItemWithdrawReq] and is_integer(storage_cen),
      do: {state, [{:perform, {:storage, {:cen, direction(module), amount, p, npc, items}}}]}

  def packet(%Zone.Handler{} = state, %module{} = _packet) when module in [ItemDepositReq, ItemWithdrawReq] do
    direction = direction(module)

    {state,
     [
       {:log, :debug, "#{label(direction)} refused (0xF82): the account storage is not open"},
       {:send, ack(direction, 0, @refused)}
     ]}
  end

  defp direction(ItemDepositReq), do: :deposit
  defp direction(ItemWithdrawReq), do: :withdraw

  @doc """
  The amount of a deposit or withdrawal after the clamp: the request, clamped to what the giving side holds and to
  the room of the receiving side; `:nothing` when that is 0.
  """
  @spec decide(direction(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: {:ok, pos_integer()} | :nothing
  def decide(direction, requested, cen, storage_cen) do
    max = Zone.Items.max_cen()

    amount =
      case direction do
        :deposit -> Enum.min([requested, cen, max - storage_cen])
        :withdraw -> Enum.min([requested, storage_cen, max - cen])
      end

    if amount > 0, do: {:ok, amount}, else: :nothing
  end

  @doc "Runs a storage request in the connection process."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:open, owner, npc, point}) do
    case Persistence.load_account_storage(owner.world_id, owner.account_id) do
      {:ok, loaded} -> {:opened, npc, point, loaded}
      {:error, :database} -> {:open_failed, owner.account_id}
    end
  end

  def perform({:cen, direction, requested, %Zone.Presence{} = p, npc, %Zone.Items{} = items}) do
    case Zone.Presence.current(p) do
      {:ok, player} -> in_range(direction, requested, npc, player, items)
      {:error, :not_on_map} -> {:refused, direction, :out_of_range}
      {:error, reason} when reason in [:map_lost, :map_timeout] -> {:error, reason}
    end
  end

  defp in_range(direction, requested, npc, player, items) do
    with {:ok, _open} <- Zone.NpcMenu.open_in_range(npc, player),
         {:ok, amount} <- decide(direction, requested, items.cen, items.storage_cen) do
      move = %{amount: amount, cen: items.cen, storage_cen: items.storage_cen}

      case Persistence.move_storage_cen(items.owner, direction, move) do
        :ok -> {:moved, direction, amount}
        {:error, reason} -> {:failed, direction, reason}
      end
    else
      :error -> {:refused, direction, :out_of_range}
      :nothing -> {:refused, direction, :nothing}
    end
  end

  @doc "The new item state and the packets of a storage request."
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:opened, npc, point, loaded}) do
    items = Zone.Items.open_storage(items, loaded)
    state = Zone.NpcMenu.opened(%{state | items: items}, npc, :storage, point)
    {state, skipped_lines(items) ++ for(packet <- Zone.Items.storage_packets(items), do: {:send, packet})}
  end

  def result(state, {:open_failed, account_id}) do
    {Zone.NpcMenu.closed(state),
     [{:log, :error, "account storage not opened: account #{account_id}, database failure"}]}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:moved, direction, amount}) do
    delta = if direction == :deposit, do: -amount, else: amount
    items = items |> Zone.Items.put_cen(items.cen + delta) |> Zone.Items.put_storage_cen(items.storage_cen - delta)

    {%{state | items: items},
     [{:send, %CharCenchangeCmd{cen: items.cen}}, {:send, ack(direction, items.storage_cen, @done)}]}
  end

  def result(state, {:refused, direction, :nothing}) do
    {state,
     [
       {:log, :debug, "#{label(direction)} refused (0xF83): nothing to move"},
       {:send, ack(direction, balance(state), @nothing)}
     ]}
  end

  # the open NPC is cleared (Zone.NpcMenu), then the refusal with the balance the connection held
  def result(state, {:refused, direction, :out_of_range}) do
    held = balance(state)
    {state, effects} = Zone.NpcMenu.result(state, :out_of_range)

    {state,
     effects ++
       [
         {:log, :debug, "#{label(direction)} refused (0xF82): out of range"},
         {:send, ack(direction, held, @refused)}
       ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{owner: owner}} = state, {:failed, direction, :database}) do
    {state,
     [
       {:log, :error, "#{failure(direction)} failed: character #{owner.character_id}, database failure"},
       {:send, ack(direction, balance(state), @failed)}
     ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{owner: owner}} = state, {:failed, direction, :mismatch}) do
    {state,
     [
       {:close, :error,
        "#{failure(direction)} failed: character #{owner.character_id}, the stored cen differs from the item state"}
     ]}
  end

  defp skipped_lines(items) do
    %{unknown: unknown, invalid: invalid} = Zone.Items.skipped(items, 6)
    id = items.owner.account_id

    for {count, text} <- [
          {unknown, "item instances of unknown items not sent"},
          {invalid, "item instances with unreadable attributes not sent"}
        ],
        count > 0,
        do: {:log, :warning, "account storage: account #{id}: #{count} #{text}"}
  end

  defp balance(%Zone.Handler{items: %Zone.Items{storage_cen: cen}}) when is_integer(cen), do: cen
  defp balance(%Zone.Handler{}), do: 0

  defp ack(:deposit, cen, error), do: %ItemDepositAck{cen: cen, error: error}
  defp ack(:withdraw, cen, error), do: %ItemWithdrawAck{cen: cen, error: error}

  defp label(:deposit), do: "storage deposit"
  defp label(:withdraw), do: "storage withdrawal"

  defp failure(:deposit), do: "storage deposit"
  defp failure(:withdraw), do: "storage withdrawal"
end
