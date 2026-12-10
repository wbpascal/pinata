defmodule Zone.BuyBack do
  @moduledoc """
  The buy-back list of a Zone connection and the buy-back request `0x3059` (flow: `docs/technical/flows/buy-back.md`):
  every item sold to the open merchant enters a list of at most 42 entries; the client learns of it with `0x305B` when
  an `Item` or `Weapon` shop opens, `0x305C` after a sale and `0x305D` for an entry that leaves, and buys an entry back
  with `0x3059 {handle}`, answered with `0x305A` (Z04 §2.5, Z31 §4.2 and §9.5, capture-validation §20.2, §26.3,
  §26.4, §29.5).

  `Zone.BuyBack` is a flow module (`Zone.Flow`, tag `:buy_back`, rule: `docs/technical/flow-modules.md`). It owns the
  state field `buy_back` of `Zone.Handler` (`t:t/0`) and changes the item state `items` after a successful write; it
  reads the open NPC `npc` and never changes it. `Zone.ShopTrade.result/2` hands each sold instance to `sold/3` and
  `Zone.NpcMenu.result/2` asks `opened/2` for the list packet of a shop that opens; both are pure. `Zone.Link` starts
  a new list at every map change; a list is never stored, so it ends with the connection.

  The list holds the sold instance with the lot sold and the key it was sold from (`entry`), oldest first. The
  handle is a counter of the connection from 0 in sale order that runs to `0xFFFE` and then starts at 0 again
  (`0xFFFF` is the original's "no handle"). The 43rd entry pushes the oldest out. A sale at a merchant that is not an
  `Item` or `Weapon` merchant (`Skill`, `WeaponTitle`) enters the list too but sends no `0x305C` and no `0x305D`
  (P02-B32 kept). An empty list sends no `0x305B`.

  The checks run in `perform/1`, as in `Zone.ShopTrade`; the first failing check answers `0x305A` with its code:

  | Check | Code |
  |---|---|
  | wrong mode (stance 1 or 2); no open NPC; open merchant out of range | `0x3669` |
  | the open NPC is not an `Item` or `Weapon` merchant | `0x3671` |
  | no entry with the handle; the entry's item has no game data row | `0x366A` |
  | level below `BuyDemandLv` | `0x366B` |
  | not enough cen for `SellPrice` × lot | `0x366C` |
  | no stack with room and no empty cell | `0x366D` |

  A buy-back is written with `Persistence.buy_back_item/1`: the price is `SellPrice` × the lot of the entry. A
  stackable entry is added to the first inventory stack of the item with room for its lot, else, and for every other
  entry, it goes into the first empty cell. An entry of a whole sale returns under its old key; the entry of a part
  sale returns into an empty cell under a new key (the old key still belongs to the rest of the stack). On success
  the client gets `0x1033`, `0x3001`, `0x305D {handle}` and `0x305A {0x3668}`, in this order (§26.3, §29.5), and the
  entry is gone.

  Each refusal writes one `debug` line before its answer: `buy-back refused (0x<code>): <reason>`. A buy-back the
  database cannot write, or whose stored state differs from the item state, closes the connection with one `error`
  line: `buy-back failed: character <id>, item <item>, <reason>`.

  Differences from the original: the list ends at every map change (the original carried it to the next map); the
  key of a whole sale is kept (the original always created a new one); a refusal for the level is answered with
  `0x305A {0x366B}` (Z04-B2 fixed: the original sent it as a purchase answer, which the client ignores); `0x305C` is
  always 105 bytes with a zero tail (P02-B16 fixed); P02-B32 kept; P02-B31 fixed in `Zone.NpcMenu`; no open NPC
  answers `0x3669` (the original answers `0x3671`, because its role check runs first). `0x305B` was read, not
  captured.
  """

  @behaviour Zone.Flow

  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemRepurchaseAck
  alias Proto.Packets.ItemRepurchaseReq
  alias Proto.Packets.ItemSellItemDeleteCmd
  alias Proto.Packets.ItemSellItemInsertCmd
  alias Proto.Packets.ItemSellItemListCmd
  alias Zone.Items.Instance

  @max_entries 42
  @attr_size 101

  @typedoc "One sold instance: its handle, the instance with the lot sold and the key it was sold from."
  @type entry :: %{handle: 0..0xFFFE, instance: Instance.t(), keeps_key?: boolean()}

  @typedoc "The list, oldest entry first (at most 42), and the next handle."
  @type t :: %{next: 0..0xFFFE, entries: [entry()]}

  @type request :: {Zone.Presence.t(), :none | Zone.NpcMenu.t(), Zone.Items.t(), t(), handle :: 0..0xFFFF}
  @type target :: {:new, 0..47} | {:stack, Instance.t()}
  @typedoc "A buy-back that passed every check: the entry, its price, the cen after it and where it goes."
  @type buy :: %{entry: entry(), price: non_neg_integer(), cen: non_neg_integer(), target: target()}

  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:refused, code :: 0..0xFFFF, reason :: String.t()}
          | {:bought_back, buy(), key :: pos_integer()}
          | {:failed, :database | :mismatch, item_id :: 0..0xFFFF}

  @typedoc "What a buy-back is decided on: the live player, the open NPC, the item state and the list."
  @type facts :: %{
          stance: integer(),
          level: integer(),
          npc: :none | :no_list | :keeps_list,
          in_range?: boolean(),
          items: Zone.Items.t(),
          list: t(),
          handle: non_neg_integer()
        }

  @type lookup :: %{item: (integer() -> {:ok, GameData.ItemInfo.t()} | :error)}
  @type refusal :: {:refuse, code :: 0..0xFFFF, reason :: String.t()}

  @doc "The empty list, as a connection starts and as a map change leaves it."
  @spec new() :: t()
  def new, do: %{next: 0, entries: []}

  @doc """
  The list after a sale (pure): `instance` as it was before the sale and the `lot` sold. The new entry gets the next
  handle; the 43rd entry pushes the oldest out. The effects (`0x305D` of the dropped entry, then `0x305C` of the new
  one) exist only while the open NPC is an `Item` or `Weapon` merchant (P02-B32).
  """
  @spec sold(Zone.Handler.t(), Instance.t(), pos_integer()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def sold(%Zone.Handler{buy_back: %{next: next, entries: entries}} = state, %Instance{} = instance, lot) do
    whole? = lot >= instance.lot
    held = if whole?, do: instance, else: Zone.Items.with_lot(instance, lot)
    entry = %{handle: next, instance: held, keeps_key?: whole?}
    {kept, dropped} = push(entries ++ [entry])

    state = %{state | buy_back: %{next: rem(next + 1, 0xFFFF), entries: kept}}

    effects =
      if lists?(state.npc),
        do: Enum.map(dropped, &{:send, %ItemSellItemDeleteCmd{handle: &1.handle}}) ++ [{:send, insert(entry)}],
        else: []

    {state, effects}
  end

  defp push(entries) when length(entries) > @max_entries do
    {dropped, kept} = Enum.split(entries, length(entries) - @max_entries)
    {kept, dropped}
  end

  defp push(entries), do: {entries, []}

  defp lists?({:open, %{role: {:merchant, kind}}}) when kind in [:item, :weapon], do: true
  defp lists?(_none_asked_or_other), do: false

  defp insert(%{handle: handle, instance: instance}) do
    {:ok, attr} = ItemAttr.encode(instance.attr)
    %ItemSellItemInsertCmd{handle: handle, item_id: instance.item_id, attr: pad(attr)}
  end

  defp pad(attr), do: attr <> :binary.copy(<<0>>, @attr_size - byte_size(attr))

  @doc """
  The list packet `0x305B` of a shop that opens (pure): every entry in list order for an `Item` or `Weapon` shop,
  nothing for an empty list or another kind of shop.
  """
  @spec opened(Zone.Handler.t(), Zone.Shop.kind()) :: Zone.Flow.effects()
  def opened(%Zone.Handler{buy_back: %{entries: []}}, _kind), do: []

  def opened(%Zone.Handler{buy_back: %{entries: entries}}, kind) when kind in [:item, :weapon] do
    items =
      for %{handle: handle, instance: instance} <- entries, into: <<>> do
        {:ok, attr} = ItemAttr.encode(instance.attr)
        <<4 + byte_size(attr), handle::little-16, instance.item_id::little-16, attr::binary>>
      end

    [{:send, %ItemSellItemListCmd{count: length(entries), items: items}}]
  end

  def opened(%Zone.Handler{}, _kind), do: []

  @doc "The request of a buy-back in the world, with the open NPC, the item state and the list."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        %ItemRepurchaseReq{handle: handle}
      ),
      do: {state, [{:perform, {:buy_back, {p, state.npc, items, state.buy_back, handle}}}]}

  @doc "Runs a buy-back in the connection process: the live player, the decision, the write."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({%Zone.Presence{} = p, npc, items, list, handle}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{} = live} -> back(live, npc, items, list, handle)
      {:error, :not_on_map} -> {:refused, 0x3669, "not on the map"}
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  defp back(live, npc, items, list, handle) do
    facts = %{
      stance: live.stance,
      level: live.character.level,
      npc: npc_kind(npc),
      in_range?: match?({:ok, _open}, Zone.NpcMenu.open_in_range(npc, live)),
      items: items,
      list: list,
      handle: handle
    }

    case {decide(facts), npc} do
      {{:ok, buy}, {:open, %{mob_name: name}}} -> write(buy, live, items, name)
      {{:refuse, code, reason}, _npc} -> {:refused, code, reason}
    end
  end

  defp npc_kind({:open, %{role: {:merchant, kind}}}) when kind in [:item, :weapon], do: :keeps_list
  defp npc_kind({:open, _open}), do: :no_list
  defp npc_kind(_none_or_asked), do: :none

  defp write(%{entry: entry} = buy, live, items, name) do
    instance = entry.instance
    stored = ItemAttr.to_stored(instance.attr)

    target =
      case buy.target do
        {:new, slot} ->
          new = %{slot: slot, upgrade: stored.upgrade, expires_at: instance.expires_at, attributes: stored.attributes}
          {:create, if(entry.keeps_key?, do: Map.put(new, :key, instance.key), else: new)}

        {:stack, %Instance{} = s} ->
          {:stack, %{key: s.key, slot: s.slot, lot: s.lot}}
      end

    written =
      Persistence.buy_back_item(%{
        owner: items.owner,
        cen: %{expected: items.cen, new: buy.cen},
        map: live.map,
        merchant: text(name),
        item_id: instance.item_id,
        lot: instance.lot,
        sold_key: instance.key,
        target: target
      })

    case written do
      {:ok, key} -> {:bought_back, buy, key}
      {:error, reason} -> {:failed, reason, instance.item_id}
    end
  end

  # a mob name is raw bytes of the client's code page
  defp text(name), do: if(String.valid?(name), do: name, else: Base.encode16(name))

  @doc "The decision on a buy-back (pure): `decide/2` with the real item rows."
  @spec decide(facts()) :: {:ok, buy()} | refusal()
  def decide(facts), do: decide(facts, %{item: &item_info/1})

  defp item_info(id) do
    case GameData.item(id) do
      {:ok, {info, _server}} -> {:ok, info}
      :error -> :error
    end
  end

  @doc """
  The decision on a buy-back (pure but for the lookup): the first failing check in the order of the original, or the
  buy-back with its price, the cen after it and its target cell.
  """
  @spec decide(facts(), lookup()) :: {:ok, buy()} | refusal()
  def decide(%{items: %Zone.Items{} = items, list: %{entries: entries}, handle: handle} = f, lookup) do
    with :ok <- check(f.stance in [1, 2], 0x3669, "wrong mode"),
         :ok <- check(f.npc != :none, 0x3669, "no open NPC"),
         :ok <- check(f.npc == :keeps_list, 0x3671, "the open NPC keeps no buy-back list"),
         :ok <- check(f.in_range?, 0x3669, "open merchant out of range"),
         {:ok, entry} <- entry(entries, handle),
         {:ok, info} <- known(lookup, entry, handle),
         :ok <- check(f.level >= info.buy_demand_lv, 0x366B, "item #{info.id} needs level #{info.buy_demand_lv}"),
         price = info.sell_price * entry.instance.lot,
         :ok <- check(items.cen >= price, 0x366C, "not enough cen"),
         {:ok, target} <- target(info, entry, items) do
      {:ok, %{entry: entry, price: price, cen: items.cen - price, target: target}}
    end
  end

  defp check(true, _code, _reason), do: :ok
  defp check(false, code, reason), do: {:refuse, code, reason}

  defp entry(entries, handle) do
    case Enum.find(entries, &(&1.handle == handle)) do
      nil -> {:refuse, 0x366A, "no entry #{handle}"}
      entry -> {:ok, entry}
    end
  end

  defp known(lookup, entry, handle) do
    case lookup.item.(entry.instance.item_id) do
      {:ok, info} -> {:ok, info}
      :error -> {:refuse, 0x366A, "entry #{handle} holds an unknown item"}
    end
  end

  defp target(info, %{instance: instance}, items) do
    stack =
      if Zone.Items.stackable?(instance),
        do:
          Enum.find(
            Zone.Items.instances(items, 9),
            &(&1.item_id == instance.item_id and &1.lot + instance.lot <= info.max_lot)
          ),
        else: nil

    case {stack, Zone.Items.first_empty(items)} do
      {%Instance{} = s, _empty} -> {:ok, {:stack, s}}
      {nil, {:ok, slot}} -> {:ok, {:new, slot}}
      {nil, :error} -> {:refuse, 0x366D, "inventory full"}
    end
  end

  @doc """
  The answer to the result of a buy-back (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the handler
  answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:refused, code, reason}),
    do:
      {state,
       [
         {:log, :debug, "buy-back refused (#{hex(code)}): #{reason}"},
         {:send, %ItemRepurchaseAck{error: code}}
       ]}

  def result(
        %Zone.Handler{items: %Zone.Items{} = items, buy_back: list} = state,
        {:bought_back, %{entry: entry} = buy, key}
      ) do
    instance =
      case buy.target do
        {:new, slot} -> %{entry.instance | key: key, box: 9, slot: slot}
        {:stack, %Instance{} = s} -> Zone.Items.with_lot(s, s.lot + entry.instance.lot)
      end

    items = items |> Zone.Items.put_cen(buy.cen) |> Zone.Items.put(instance)
    list = %{list | entries: Enum.reject(list.entries, &(&1.handle == entry.handle))}
    cell = {9, instance.slot}

    {%{state | items: items, buy_back: list},
     [
       {:send, %CharCenchangeCmd{cen: buy.cen}},
       {:send, Zone.Items.cell_change(cell, cell, instance)},
       {:send, %ItemSellItemDeleteCmd{handle: entry.handle}},
       {:send, %ItemRepurchaseAck{error: 0x3668}}
     ]}
  end

  def result(state, {:failed, reason, item_id}),
    do: {state, [{:close, :error, "buy-back failed: character #{id(state)}, item #{item_id}, #{failure(reason)}"}]}

  defp failure(:database), do: "database failure"
  defp failure(:mismatch), do: "the item state differs from the database"

  defp id(%Zone.Handler{items: %Zone.Items{owner: owner}}), do: owner.character_id

  defp hex(code), do: "0x" <> Integer.to_string(code, 16)
end
