defmodule Zone.ShopTrade do
  @moduledoc """
  Buying from and selling to the open merchant (flow: `docs/technical/flows/shop.md`): the purchase `0x3003`,
  answered with `0x3004`, and the sale `0x3006`, answered with `0x3005`; a purchase or sale that is made also sends
  the new cen `0x1033` and the changed cell `0x3001` (Z04 §2: `NPCRole_Merchant::nrm_ItemBuy`,
  `NPCRole_Merchant::nrm_ItemSell`).

  `Zone.ShopTrade` is a flow module (`Zone.Flow`, tag `:shop`, rule: `docs/technical/flow-modules.md`) and the first
  item flow. It owns the state field `items` of `Zone.Handler` (`Zone.Items`) for these two requests; it reads `npc`
  (the open NPC of `Zone.NpcMenu`) and never changes it.

  The checks run in `perform/1`, not in `packet/2`: the original's order puts the mode and the range of the merchant,
  which need the live player of the map instance, before and between the checks of the item state. So `packet/2`
  only builds the request with the item state and the open NPC, and `perform/1` reads the live player
  (`Zone.Presence.current/1`), runs the pure decisions `decide_buy/1` and `decide_sell/1` on the item state of the
  request and only then calls `Persistence.buy_item/1` or `Persistence.sell_item/1`. `result/2` replaces the item
  state after a successful write.

  Purchase, first failing check answers `0x3004` with its code: wrong mode `0x204`; no open merchant in range
  `0x203`; unknown item `0x203`; level below `BuyDemandLv` `0x211`; not on the shop list `0x203`; not sold for cen
  (`Zone.Shop.price/1`) `0x203`; a lot 0 of a stackable item `0x203`; too expensive `0x203`; a second bind item `0x20D`; a class that
  cannot be created (`Zone.Items.fresh/2`) `0x203`; inventory full `0x20A`. The lot of a stackable item is capped at
  `MaxLot` before the price check (any other item counts as one), and goes onto the first stack with room for all
  of it, else into the first empty cell.

  Sale, first failing check answers `0x3005` with its code: wrong mode `0x382`; no open merchant `0x382`; slot
  outside the inventory `0x384`; an empty cell, an unknown item or an unreadable instance `0x383`; the belong row
  forbids the sale `0x38F`; lot above `MaxLot` `0x385`; open merchant out of range `0x382`; no sell price `0x383`;
  lot 0 `0x383`; cen above the maximum `0x383`. A lot at or above the instance's (or any lot of an item that does not
  stack) sells the whole instance for `SellPrice` × lot.

  Each refusal writes one `debug` line before its answer: `purchase refused (0x<code>): <reason>`,
  `sale refused (0x<code>): <reason>`. A purchase the database cannot write answers `0x3004 {0x206}` and writes
  `purchase failed: character <id>, item <item>, database failure` (`error`); the connection stays open. A
  purchase whose stored state differs from the item state and every failed sale close the connection with one
  `error` line: `purchase failed: …` or `sale failed: character <id>, item <item>, <reason>`.

  A sale hands the sold instance to `Zone.BuyBack.sold/3`, whose `0x305C` goes between the `0x3001` and the
  `0x3005 {0x381}`.

  Differences from the original: Z04-B1 fixed (a sale without an open merchant is answered with `0x3005 {0x382}`,
  not `0x3004 {0x203}`); Z04-B6 kept (the client shows nothing for `0x203`, `0x204` and `0x206`); the fame `0x106F`
  and the gamble coins `0xBC04` after a purchase are not sent; the lot
  is capped before the price check; a lot 0 of a stackable item and a sale of lot 0 are refused (`0x203`, `0x383`)
  where the original wrote a purchase or sale of nothing, and a lot 0 of an item that does not stack buys one; an
  unknown item ID and a sale of an empty cell, an unknown item or an unreadable instance are answered (the original
  sent nothing); goods of a class `Zone.Items.fresh/2` cannot create are refused.
  """

  @behaviour Zone.Flow

  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemBuyAck
  alias Proto.Packets.ItemBuyReq
  alias Proto.Packets.ItemSellAck
  alias Proto.Packets.ItemSellReq
  alias Zone.Items.Instance

  # the cen column is a bigint
  @max_cen 9_223_372_036_854_775_807

  @type request ::
          {:buy, Zone.Presence.t(), :none | Zone.NpcMenu.t(), Zone.Items.t(), item_id :: 0..0xFFFF,
           lot :: non_neg_integer()}
          | {:sell, Zone.Presence.t(), :none | Zone.NpcMenu.t(), Zone.Items.t(), slot :: 0..255,
             lot :: non_neg_integer()}

  @typedoc "A purchase that passed every check: the lot bought, the cen after it and where it goes."
  @type purchase :: %{
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          cen: non_neg_integer(),
          target: {:new, 0..47, ItemAttr.t()} | {:stack, Instance.t()}
        }

  @typedoc "A sale that passed every check: the instance, the lot sold and the cen after it."
  @type sale :: %{instance: Instance.t(), lot: pos_integer(), cen: non_neg_integer()}

  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:refused, :buy | :sell, code :: 0..0xFFFF, reason :: String.t()}
          | {:bought, purchase(), key :: pos_integer()}
          | {:sold, sale()}
          | {:failed, :buy | :sell, :database | :mismatch, item_id :: 0..0xFFFF}

  @typedoc "What a purchase is decided on: the live player, the open merchant, the item and the item state."
  @type buy_facts :: %{
          stance: integer(),
          level: integer(),
          open?: boolean(),
          item_id: 0..0xFFFF,
          item: {:ok, GameData.ItemInfo.t()} | :error,
          listed?: boolean(),
          price: Zone.Shop.price() | :none,
          items: Zone.Items.t(),
          lot: non_neg_integer()
        }

  @typedoc "What a sale is decided on: the live player, the open merchant and the item state."
  @type sell_facts :: %{
          stance: integer(),
          merchant?: boolean(),
          in_range?: boolean(),
          items: Zone.Items.t(),
          slot: non_neg_integer(),
          lot: non_neg_integer()
        }

  @typedoc "The lookups of a sale: the item row of an ID and the belong row of an instance."
  @type lookup :: %{
          item: (integer() -> {:ok, GameData.ItemInfo.t()} | :error),
          belong: (Instance.t(), GameData.ItemInfo.t() -> {:ok, GameData.BelongTypeInfo.t()} | :error)
        }

  @type refusal :: {:refuse, code :: 0..0xFFFF, reason :: String.t()}

  @doc "The request of a purchase or a sale in the world, with the open NPC and the item state."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        %ItemBuyReq{item_id: id, lot: lot}
      ),
      do: {state, [{:perform, {:shop, {:buy, p, state.npc, items, id, lot}}}]}

  def packet(
        %Zone.Handler{step: :in_world, presence: %Zone.Presence{} = p, items: %Zone.Items{} = items} = state,
        %ItemSellReq{slot: slot, lot: lot}
      ),
      do: {state, [{:perform, {:shop, {:sell, p, state.npc, items, slot, lot}}}]}

  @doc "Runs a purchase or a sale in the connection process: the live player, the decision, the write."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({kind, %Zone.Presence{} = p, npc, items, id_or_slot, lot}) do
    case Zone.Presence.current(p) do
      {:ok, %Zone.Player{} = live} -> trade(kind, live, npc, items, id_or_slot, lot)
      {:error, :not_on_map} -> {:refused, kind, not_on_map(kind), "not on the map"}
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  defp not_on_map(:buy), do: 0x203
  defp not_on_map(:sell), do: 0x382

  defp trade(:buy, live, npc, items, item_id, lot) do
    merchant =
      case Zone.NpcMenu.open_in_range(npc, live) do
        {:ok, %{role: {:merchant, _kind}, mob_name: name}} -> {:ok, name}
        _none_or_other_role -> :none
      end

    item =
      case GameData.item(item_id) do
        {:ok, {info, _server}} -> {:ok, info}
        :error -> :error
      end

    facts = %{
      stance: live.stance,
      level: live.character.level,
      open?: merchant != :none,
      item_id: item_id,
      item: item,
      listed?: listed?(merchant, item_id),
      price: price(item),
      items: items,
      lot: lot
    }

    case {decide_buy(facts), merchant} do
      {{:ok, purchase}, {:ok, name}} -> buy(purchase, live, items, name)
      {{:refuse, code, reason}, _merchant} -> {:refused, :buy, code, reason}
    end
  end

  defp trade(:sell, live, npc, items, slot, lot) do
    facts = %{
      stance: live.stance,
      merchant?: match?({:open, %{role: {:merchant, _kind}}}, npc),
      in_range?: match?({:ok, _open}, Zone.NpcMenu.open_in_range(npc, live)),
      items: items,
      slot: slot,
      lot: lot
    }

    case {decide_sell(facts), npc} do
      {{:ok, sale}, {:open, %{mob_name: name}}} -> sell(sale, live, items, name)
      {{:refuse, code, reason}, _npc} -> {:refused, :sell, code, reason}
    end
  end

  defp listed?({:ok, name}, item_id), do: Zone.Shop.sells?(name, item_id)
  defp listed?(:none, _item_id), do: false

  defp price({:ok, info}), do: Zone.Shop.price(info)
  defp price(:error), do: :none

  defp buy(purchase, live, items, name) do
    target =
      case purchase.target do
        {:new, slot, attr} ->
          stored = ItemAttr.to_stored(attr)
          {:create, %{slot: slot, upgrade: stored.upgrade, expires_at: nil, attributes: stored.attributes}}

        {:stack, %Instance{} = i} ->
          {:stack, %{key: i.key, slot: i.slot, lot: i.lot}}
      end

    written =
      Persistence.buy_item(%{
        owner: items.owner,
        cen: %{expected: items.cen, new: purchase.cen},
        map: live.map,
        merchant: text(name),
        item_id: purchase.item_id,
        lot: purchase.lot,
        target: target
      })

    case written do
      {:ok, key} -> {:bought, purchase, key}
      {:error, reason} -> {:failed, :buy, reason, purchase.item_id}
    end
  end

  defp sell(%{instance: instance} = sale, live, items, name) do
    written =
      Persistence.sell_item(%{
        owner: items.owner,
        cen: %{expected: items.cen, new: sale.cen},
        map: live.map,
        merchant: text(name),
        item_id: instance.item_id,
        lot: sale.lot,
        instance: %{key: instance.key, slot: instance.slot, lot: instance.lot}
      })

    case written do
      :ok -> {:sold, sale}
      {:error, reason} -> {:failed, :sell, reason, instance.item_id}
    end
  end

  # a mob name is raw bytes of the client's code page
  defp text(name), do: if(String.valid?(name), do: name, else: Base.encode16(name))

  @doc """
  The decision on a purchase (pure): the first failing check in the order of the original, or the purchase with the
  capped lot, the cen after it and its target cell.
  """
  @spec decide_buy(buy_facts()) :: {:ok, purchase()} | refusal()
  def decide_buy(%{items: %Zone.Items{} = items, item_id: id} = f) do
    with :ok <- check(f.stance in [1, 2], 0x204, "wrong mode"),
         :ok <- check(f.open?, 0x203, "no open merchant in range"),
         {:ok, info} <- known(f.item, id),
         :ok <- check(f.level >= info.buy_demand_lv, 0x211, "item #{id} needs level #{info.buy_demand_lv}"),
         :ok <- check(f.listed?, 0x203, "item #{id} is not on the shop list"),
         {:ok, price} <- cen_price(f.price, id),
         {:ok, lot} <- buy_lot(info, f.lot),
         :ok <- check(lot * price <= items.cen, 0x203, "too expensive"),
         :ok <- check(not second_bind?(info, items), 0x20D, "a second bind item"),
         {:ok, attr} <- created(info, lot),
         {:ok, target} <- target(info, lot, attr, items) do
      {:ok, %{item_id: id, lot: lot, cen: items.cen - lot * price, target: target}}
    end
  end

  defp check(true, _code, _reason), do: :ok
  defp check(false, code, reason), do: {:refuse, code, reason}

  defp known({:ok, info}, _id), do: {:ok, info}
  defp known(:error, id), do: {:refuse, 0x203, "unknown item #{id}"}

  defp cen_price({:cen, price}, _id), do: {:ok, price}
  defp cen_price({:refused, kind}, id), do: {:refuse, 0x203, "item #{id} is not sold for cen (#{kind})"}
  defp cen_price(:none, id), do: {:refuse, 0x203, "item #{id} is not sold for cen (none)"}

  defp buy_lot(info, lot) do
    lot = if stacks?(info), do: min(lot, info.max_lot), else: 1
    if lot < 1, do: {:refuse, 0x203, "lot 0"}, else: {:ok, lot}
  end

  defp stacks?(%GameData.ItemInfo{class: class}), do: match?({:ok, _max}, ItemAttr.max_wire_lot(class))

  defp second_bind?(%GameData.ItemInfo{class: :binditem}, items),
    do: Enum.any?(Zone.Items.instances(items, 9), &(&1.attr.class == :binditem))

  defp second_bind?(%GameData.ItemInfo{}, _items), do: false

  defp created(info, lot) do
    case Zone.Items.fresh(info, lot) do
      {:ok, attr} -> {:ok, attr}
      :error -> {:refuse, 0x203, "class #{info.class} cannot be created"}
    end
  end

  defp target(info, lot, attr, items) do
    stack =
      if stacks?(info),
        do: Enum.find(Zone.Items.instances(items, 9), &(&1.item_id == info.id and &1.lot + lot <= info.max_lot)),
        else: nil

    case {stack, Zone.Items.first_empty(items)} do
      {%Instance{} = instance, _empty} -> {:ok, {:stack, instance}}
      {nil, {:ok, slot}} -> {:ok, {:new, slot, attr}}
      {nil, :error} -> {:refuse, 0x20A, "inventory full"}
    end
  end

  @doc "The decision on a sale (pure) with the game data lookups: `decide_sell/2` with the real item and belong rows."
  @spec decide_sell(sell_facts()) :: {:ok, sale()} | refusal()
  def decide_sell(facts), do: decide_sell(facts, %{item: &item_info/1, belong: &Zone.Items.belong/2})

  defp item_info(id) do
    case GameData.item(id) do
      {:ok, {info, _server}} -> {:ok, info}
      :error -> :error
    end
  end

  @doc """
  The decision on a sale (pure but for the lookups): the first failing check in the order of the original, or the
  sale with the lot sold and the cen after it.
  """
  @spec decide_sell(sell_facts(), lookup()) :: {:ok, sale()} | refusal()
  def decide_sell(%{items: %Zone.Items{} = items, slot: slot} = f, lookup) do
    with :ok <- check(f.stance in [1, 2], 0x382, "wrong mode"),
         :ok <- check(f.merchant?, 0x382, "no open merchant"),
         :ok <- check(slot < Zone.Items.inventory_size(), 0x384, "slot #{slot} is outside the inventory"),
         {:ok, instance} <- occupant(items, slot),
         {:ok, info} <- sold_item(lookup, instance, slot),
         :ok <- sellable(lookup, instance, info),
         :ok <- check(instance.lot <= info.max_lot, 0x385, "lot #{instance.lot} above MaxLot #{info.max_lot}"),
         :ok <- check(f.in_range?, 0x382, "open merchant out of range"),
         :ok <- check(info.sell_price > 0, 0x383, "item #{info.id} has no sell price"),
         :ok <- check(f.lot != 0, 0x383, "lot 0") do
      sold = if not stacks?(info) or f.lot >= instance.lot, do: instance.lot, else: f.lot
      cen = items.cen + sold * info.sell_price

      if cen > @max_cen,
        do: {:refuse, 0x383, "cen above the maximum"},
        else: {:ok, %{instance: instance, lot: sold, cen: cen}}
    end
  end

  defp occupant(items, slot) do
    case Zone.Items.fetch(items, 9, slot) do
      {:ok, instance} -> {:ok, instance}
      {:error, :empty} -> {:refuse, 0x383, "cell #{slot} is empty"}
      {:error, :unknown} -> {:refuse, 0x383, "cell #{slot} holds an unknown item"}
      {:error, :invalid} -> {:refuse, 0x383, "cell #{slot} holds an unreadable instance"}
    end
  end

  defp sold_item(lookup, instance, slot) do
    case lookup.item.(instance.item_id) do
      {:ok, info} -> {:ok, info}
      :error -> {:refuse, 0x383, "cell #{slot} holds an unknown item"}
    end
  end

  defp sellable(lookup, instance, info) do
    case lookup.belong.(instance, info) do
      {:ok, %GameData.BelongTypeInfo{no_sell: 0}} -> :ok
      {:ok, %GameData.BelongTypeInfo{}} -> {:refuse, 0x38F, "item #{instance.item_id} may not be sold"}
      :error -> {:refuse, 0x38F, "item #{instance.item_id} may not be sold"}
    end
  end

  @doc """
  The answer to the result of a purchase or a sale (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the
  handler answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:refused, :buy, code, reason}),
    do: {state, [{:log, :debug, "purchase refused (#{hex(code)}): #{reason}"}, {:send, %ItemBuyAck{code: code}}]}

  def result(state, {:refused, :sell, code, reason}),
    do: {state, [{:log, :debug, "sale refused (#{hex(code)}): #{reason}"}, {:send, %ItemSellAck{code: code}}]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:bought, purchase, key}) do
    instance =
      case purchase.target do
        {:new, slot, attr} ->
          %Instance{
            key: key,
            box: 9,
            slot: slot,
            item_id: purchase.item_id,
            lot: purchase.lot,
            upgrade: 0,
            expires_at: nil,
            attr: attr
          }

        {:stack, %Instance{} = i} ->
          Zone.Items.with_lot(i, i.lot + purchase.lot)
      end

    items = items |> Zone.Items.put_cen(purchase.cen) |> Zone.Items.put(instance)
    cell = {9, instance.slot}

    {%{state | items: items},
     [
       {:send, %CharCenchangeCmd{cen: purchase.cen}},
       {:send, Zone.Items.cell_change(cell, cell, instance)},
       {:send, %ItemBuyAck{code: 0x201}}
     ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:sold, %{instance: instance} = sale}) do
    {items, content} =
      if sale.lot == instance.lot do
        {Zone.Items.delete(items, 9, instance.slot), :empty}
      else
        left = Zone.Items.with_lot(instance, instance.lot - sale.lot)
        {Zone.Items.put(items, left), left}
      end

    cell = {9, instance.slot}

    {state, listed} = Zone.BuyBack.sold(%{state | items: Zone.Items.put_cen(items, sale.cen)}, instance, sale.lot)

    {state,
     [{:send, %CharCenchangeCmd{cen: sale.cen}}, {:send, Zone.Items.cell_change(cell, cell, content)}] ++
       listed ++ [{:send, %ItemSellAck{code: 0x381}}]}
  end

  def result(state, {:failed, :buy, :database, item_id}),
    do:
      {state,
       [
         {:log, :error, "purchase failed: character #{id(state)}, item #{item_id}, database failure"},
         {:send, %ItemBuyAck{code: 0x206}}
       ]}

  def result(state, {:failed, :buy, :mismatch, item_id}),
    do: {state, [{:close, :error, "purchase failed: character #{id(state)}, item #{item_id}, #{failure(:mismatch)}"}]}

  def result(state, {:failed, :sell, reason, item_id}),
    do: {state, [{:close, :error, "sale failed: character #{id(state)}, item #{item_id}, #{failure(reason)}"}]}

  defp failure(:database), do: "database failure"
  defp failure(:mismatch), do: "the item state differs from the database"

  defp id(%Zone.Handler{items: %Zone.Items{owner: owner}}), do: owner.character_id

  defp hex(code), do: "0x" <> Integer.to_string(code, 16)
end
