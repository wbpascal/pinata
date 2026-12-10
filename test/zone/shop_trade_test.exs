defmodule Zone.ShopTradeTest do
  # The shop flow (Zone.ShopTrade): the pure decisions, then the flow called directly. The test process is the
  # connection, a map instance RouN of world 200 with the real block data and NPCs, TestFlow runs the effects. No
  # sockets (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  alias Persistence.Character
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.ActNpcmenuopenAck
  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemBuyAck
  alias Proto.Packets.ItemBuyReq
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemSellAck
  alias Proto.Packets.ItemSellItemInsertCmd
  alias Proto.Packets.ItemSellReq
  alias Zone.Items
  alias Zone.Items.Instance
  alias Zone.ShopTrade

  @moduletag capture_log: true

  # RouN: Blacksmith James (5645, 8824, Merchant Weapon) is within 1000 units of the smiths' point; the item
  # merchant Pey (6992, 6571, Merchant Item) of the point near Pey.
  @smiths {5680, 8680}
  @pey {6992, 6600}

  @owner %{world_id: 0, account_id: 1, character_id: 2}

  # -- the pure decisions

  defp info(id) do
    {:ok, info} = GameData.fetch(GameData.ItemInfo, id)
    info
  end

  defp instance(slot, item_id, lot, attr \\ :default) do
    attr =
      case attr do
        :default -> item_id |> info() |> Map.fetch!(:class) |> ItemAttr.default() |> lot_attr(lot)
        attr -> attr
      end

    %Instance{key: 100 + slot, box: 9, slot: slot, item_id: item_id, lot: lot, upgrade: 0, expires_at: nil, attr: attr}
  end

  defp lot_attr(%ItemAttr.Lot{} = attr, lot), do: %{attr | lot: lot}
  defp lot_attr(attr, _lot), do: attr

  defp items(instances, cen) do
    initial = Items.new(@owner, %{cen: cen, hp_stones: 0, sp_stones: 0, instances: []})
    Enum.reduce(instances, initial, &Items.put(&2, &1))
  end

  defp full(items), do: Enum.reduce(0..47, items, &Items.put(&2, instance(&1, 751, 1)))

  # a purchase of one 3500 (bytelot, MaxLot 50) for 10 cen each that succeeds
  defp buy_facts(changes \\ %{}) do
    Map.merge(
      %{
        stance: 1,
        level: 1,
        open?: true,
        item_id: 3500,
        item: {:ok, info(3500)},
        listed?: true,
        price: {:cen, 10},
        items: items([], 1000),
        lot: 1
      },
      changes
    )
  end

  defp change_item(f, changes), do: %{f | item: {:ok, struct!(elem(f.item, 1), changes)}}

  defp bind_instance, do: instance(0, 3500, 1, ItemAttr.default(:binditem))

  # the checks of a purchase in their order: code, reason, how to break it
  defp buy_rows do
    [
      {0x204, "wrong mode", &%{&1 | stance: 3}},
      {0x203, "no open merchant in range", &%{&1 | open?: false}},
      {0x203, "unknown item 3500", &%{&1 | item: :error}},
      {0x211, "item 3500 needs level 20", &change_item(&1, buy_demand_lv: 20)},
      {0x203, "item 3500 is not on the shop list", &%{&1 | listed?: false}},
      {0x203, "item 3500 is not sold for cen (fame)", &%{&1 | price: {:refused, :fame}}},
      {0x203, "lot 0", &%{&1 | lot: 0}},
      {0x203, "too expensive", &%{&1 | items: Items.put_cen(&1.items, 5)}},
      {0x20D, "a second bind item",
       &(&1 |> change_item(class: :binditem) |> Map.update!(:items, fn i -> Items.put(i, bind_instance()) end))},
      {0x203, "class riding cannot be created", &change_item(&1, class: :riding)},
      {0x20A, "inventory full", &%{&1 | items: full(&1.items)}}
    ]
  end

  # the checks of a sale in their order, on {facts, lookup}
  defp sell_base do
    lookup = %{item: &item_row/1, belong: &Items.belong/2}
    facts = %{stance: 1, merchant?: true, in_range?: true, items: items([instance(1, 3500, 8)], 1000), slot: 1, lot: 1}
    {facts, lookup}
  end

  defp item_row(id) do
    case GameData.item(id) do
      {:ok, {info, _server}} -> {:ok, info}
      :error -> :error
    end
  end

  defp facts({f, l}, changes), do: {Map.merge(f, changes), l}

  defp item_change({f, l}, changes) do
    old = l.item
    {f, %{l | item: fn id -> with {:ok, i} <- old.(id), do: {:ok, struct!(i, changes)} end}}
  end

  defp sell_rows do
    [
      {0x382, "wrong mode", &facts(&1, %{stance: 3})},
      {0x382, "no open merchant", &facts(&1, %{merchant?: false})},
      {0x384, "slot 48 is outside the inventory", &facts(&1, %{slot: 48})},
      {0x383, "cell 1 holds an unknown item", fn {f, l} -> {f, %{l | item: fn _id -> :error end}} end},
      {0x38F, "item 3500 may not be sold", fn {f, l} -> {f, %{l | belong: fn _i, _info -> :error end}} end},
      {0x385, "lot 8 above MaxLot 4", &item_change(&1, max_lot: 4)},
      {0x382, "open merchant out of range", &facts(&1, %{in_range?: false})},
      {0x383, "item 3500 has no sell price", &item_change(&1, sell_price: 0)},
      {0x383, "lot 0", &facts(&1, %{lot: 0})},
      {0x383, "cen above the maximum",
       fn {f, l} -> {%{f | items: Items.put_cen(f.items, 9_223_372_036_854_775_802)}, l} end}
    ]
  end

  defp sell({f, l}), do: ShopTrade.decide_sell(f, l)

  describe "decide_buy/1" do
    test "the base facts succeed: one 3500 into the first empty cell" do
      assert {:ok, %{item_id: 3500, lot: 1, cen: 990, target: {:new, 0, %ItemAttr.Lot{lot: 1}}}} =
               ShopTrade.decide_buy(buy_facts())
    end

    test "each check alone" do
      for {code, reason, break} <- buy_rows() do
        assert ShopTrade.decide_buy(break.(buy_facts())) == {:refuse, code, reason}
      end
    end

    test "the order: a check broken together with every later one still answers" do
      rows = buy_rows()

      for {{code, reason, _break}, i} <- Enum.with_index(rows) do
        # a bind item and a mount do not stack, so their lot counts one: rows 9 and 10 cannot break with the lot 0
        later = rows |> Enum.with_index() |> Enum.drop(i) |> Enum.reject(fn {_row, j} -> i == 6 and j in [8, 9] end)
        facts = later |> Enum.reverse() |> Enum.reduce(buy_facts(), fn {{_c, _r, b}, _j}, f -> b.(f) end)
        assert ShopTrade.decide_buy(facts) == {:refuse, code, reason}, "row #{i + 1}"
      end
    end

    test "a price refusal of each kind" do
      for kind <- [:item_money, :guild_token, :fame, :coin, :none] do
        assert {:refuse, 0x203, "item 3500 is not sold for cen (#{kind})"} ==
                 ShopTrade.decide_buy(buy_facts(%{price: {:refused, kind}}))
      end
    end

    test "the lot is capped at MaxLot, then priced; any other class counts one" do
      el1 = info(8000)
      assert {el1.class, el1.max_lot} == {:upsource, 10}
      facts = buy_facts(%{item_id: 8000, item: {:ok, el1}, price: {:cen, 270}, items: items([], 5000), lot: 99})
      assert {:ok, %{lot: 10, cen: 2300, target: {:new, 0, %ItemAttr.Lot{lot: 10}}}} = ShopTrade.decide_buy(facts)

      mace = buy_facts(%{item_id: 751, item: {:ok, info(751)}, price: {:cen, 69}, lot: 5})

      assert {:ok, %{lot: 1, cen: 931, target: {:new, 0, %ItemAttr.Weapon{option_flag: 1}}}} =
               ShopTrade.decide_buy(mace)

      # a lot 0 of an item that does not stack is one
      assert {:ok, %{lot: 1}} = ShopTrade.decide_buy(%{mace | lot: 0})
    end

    test "the target: the first stack with room for the whole lot, else the first empty cell" do
      el1 = info(8000)
      base = buy_facts(%{item_id: 8000, item: {:ok, el1}, price: {:cen, 270}, lot: 6})

      four = instance(3, 8000, 4)
      assert {:ok, %{target: {:stack, ^four}}} = ShopTrade.decide_buy(%{base | items: items([four], 5000)})

      five = instance(3, 8000, 5)
      assert {:ok, %{target: {:new, 0, _}}} = ShopTrade.decide_buy(%{base | items: items([five], 5000)})

      low = instance(5, 8000, 2)
      high = instance(7, 8000, 1)
      assert {:ok, %{target: {:stack, ^low}}} = ShopTrade.decide_buy(%{base | items: items([high, low], 5000)})
    end

    test "a stack over MaxLot is never a target; a full inventory buys onto a stack with room" do
      over = instance(0, 3500, 60)
      assert {:ok, %{target: {:new, 1, _}}} = ShopTrade.decide_buy(buy_facts(%{items: items([over], 1000)}))

      no_room = items([], 1000) |> full() |> Items.put(instance(4, 3500, 50))
      assert {:refuse, 0x20A, "inventory full"} = ShopTrade.decide_buy(buy_facts(%{items: no_room}))

      room = items([], 1000) |> full() |> Items.put(instance(4, 3500, 49))
      assert {:ok, %{target: {:stack, %Instance{slot: 4}}}} = ShopTrade.decide_buy(buy_facts(%{items: room}))
    end
  end

  describe "decide_sell/2" do
    test "the base facts succeed: one of eight" do
      assert {:ok, %{instance: %Instance{slot: 1, lot: 8}, lot: 1, cen: 1006}} = sell(sell_base())
      assert {:ok, %{lot: 1}} = ShopTrade.decide_sell(elem(sell_base(), 0))
    end

    test "each check alone" do
      for {code, reason, break} <- sell_rows() do
        assert sell(break.(sell_base())) == {:refuse, code, reason}
      end
    end

    test "the order: a check broken together with every later one still answers" do
      rows = sell_rows()

      for {{code, reason, _break}, i} <- Enum.with_index(rows) do
        broken = rows |> Enum.drop(i) |> Enum.reverse() |> Enum.reduce(sell_base(), fn {_c, _r, b}, s -> b.(s) end)
        assert sell(broken) == {:refuse, code, reason}, "row #{i + 1}"
      end
    end

    test "the lot sold: the whole instance, or a part" do
      assert {:ok, %{lot: 8, cen: 1048}} = sell(facts(sell_base(), %{lot: 8}))
      assert {:ok, %{lot: 8}} = sell(facts(sell_base(), %{lot: 200}))
      assert {:ok, %{lot: 3, cen: 1018}} = sell(facts(sell_base(), %{lot: 3}))

      mace = items([instance(1, 751, 1)], 0)
      assert {:ok, %{lot: 1, cen: 15}} = sell(facts(sell_base(), %{items: mace, lot: 5}))
    end

    test "the occupant of the cell and the belong row" do
      for {occupant, text} <- [unknown: "holds an unknown item", invalid: "holds an unreadable instance"] do
        items = %{items([], 0) | cells: %{{9, 1} => occupant}}
        assert sell(facts(sell_base(), %{items: items})) == {:refuse, 0x383, "cell 1 #{text}"}
      end

      assert sell(facts(sell_base(), %{slot: 2})) == {:refuse, 0x383, "cell 2 is empty"}

      ring = items([instance(1, 2257, 1)], 0)

      assert ShopTrade.decide_sell(%{elem(sell_base(), 0) | items: ring}) ==
               {:refuse, 0x38F, "item 2257 may not be sold"}

      over = items([instance(1, 3500, 60)], 0)
      assert sell(facts(sell_base(), %{items: over})) == {:refuse, 0x385, "lot 60 above MaxLot 50"}
    end
  end

  # -- the flow

  setup context do
    if context[:describe] in ["decide_buy/1", "decide_sell/2"] do
      :ok
    else
      :ok = TestSessions.empty_accounts()
      {:ok, uid} = Persistence.create_account("shoptrade", "pw")
      map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")

      on_exit(fn ->
        Application.put_env(:pinata, :game_log_enabled, true)
        rename_back()
      end)

      %{uid: uid, map: map}
    end
  end

  # A character at the point with the attributes and the seeded inventory cells {slot, item, lot}, entered and in
  # the world; its id and the state of its connection.
  defp in_world!(%{uid: uid}, {x, y}, attrs, seeds \\ []) do
    c =
      Factory.character(
        uid,
        Map.merge(%{world_id: 200, name: "Shop1", login_map: "RouN", login_x: x, login_y: y}, attrs)
      )

    for {slot, item_id, lot} <- seeds do
      :stored =
        Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: "Shop1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {c.id, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self(), items: items}}
  end

  # The run of the effects and the captured log.
  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp buy(state, item_id, lot \\ 1),
    do: run(fn -> ShopTrade.packet(state, %ItemBuyReq{item_id: item_id, lot: lot}) end)

  defp sell(state, slot, lot), do: run(fn -> ShopTrade.packet(state, %ItemSellReq{slot: slot, lot: lot}) end)

  defp npc(map, mob_name), do: map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.mob_name == mob_name))

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  # the shop of the merchant opened with a click and 0x201D {1}
  defp open!(map, state, mob_name) do
    {%{state: asked}, _log} =
      run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: npc(map, mob_name).handle}) end)

    {%{state: %{npc: {:open, _}} = opened}, _log} =
      run(fn -> Zone.NpcMenu.packet(asked, %ActNpcmenuopenAck{ack: 1}) end)

    opened
  end

  # a stackable good of Pey sold for cen: El1 (upsource, MaxLot 10, BuyPrice 270)
  defp pey_good do
    {:ok, goods} = Zone.Shop.goods("RouItemMctPey")
    good = info(8000)
    assert Enum.any?(goods, &match?({_slot, 8000}, &1))
    assert {good.class, good.max_lot, Zone.Shop.price(good)} == {:upsource, 10, {:cen, 270}}
    good
  end

  defp table_off do
    Persistence.Repo.active().query!("ALTER TABLE game_log RENAME TO game_log_off")
  end

  defp rename_back do
    repo = Persistence.Repo.active()
    off? = match?({:ok, _}, repo.query("SELECT 1 FROM game_log_off"))
    if off?, do: repo.query!("ALTER TABLE game_log_off RENAME TO game_log")
  end

  defp count(log, pattern), do: length(Regex.scan(pattern, log))

  test "buy 751 at James: cen, cell and answer; the item state and the database follow", %{map: map} = t do
    {id, state} = in_world!(t, @smiths, %{money: 100})
    state = open!(map, state, "RouSmithJames")

    {%{sent: sent, state: after_buy, closed?: false}, _log} = buy(state, 751)

    assert [
             %CharCenchangeCmd{cen: 31},
             %ItemCellchangeCmd{location: 0x2400, exchange: 0x2400},
             %ItemBuyAck{code: 0x201}
           ] = sent

    assert after_buy.items.cen == 31

    assert {:ok, %Instance{item_id: 751, lot: 1, key: key, attr: %ItemAttr.Weapon{option_flag: 1}}} =
             Items.fetch(after_buy.items, 9, 0)

    assert Factory.cen(id) == 31
    assert Factory.item_instances({:character, id}) == [{9, 0, 751, 1}]
    assert Persistence.Repo.active().get!(Persistence.ItemInstance, key).item_id == 751
  end

  test "buy at Pey onto a stack and into an empty cell", %{map: map} = t do
    good = pey_good()
    {:cen, price} = Zone.Shop.price(good)
    {id, state} = in_world!(t, @pey, %{money: 100_000}, [{0, 751, 1}, {1, good.id, 1}])
    state = open!(map, state, "RouItemMctPey")

    {%{sent: sent, state: state}, _log} = buy(state, good.id, 2)
    assert [%CharCenchangeCmd{cen: cen}, %ItemCellchangeCmd{location: 0x2401}, %ItemBuyAck{code: 0x201}] = sent
    assert cen == 100_000 - 2 * price
    assert {:ok, %Instance{lot: 3}} = Items.fetch(state.items, 9, 1)

    {%{sent: [_, %ItemCellchangeCmd{location: 0x2402}, %ItemBuyAck{code: 0x201}], state: state}, _log} =
      buy(state, good.id, good.max_lot)

    assert Factory.cen(id) == state.items.cen

    assert Factory.item_instances({:character, id}) == [
             {9, 0, 751, 1},
             {9, 1, good.id, 3},
             {9, 2, good.id, good.max_lot}
           ]
  end

  test "purchases refused: no open NPC, walked away, too expensive, not listed, inventory full", %{map: map} = t do
    {id, state} = in_world!(t, @smiths, %{money: 50})
    {%{sent: [%ItemBuyAck{code: 0x203}], closed?: false}, log} = buy(state, 751)
    assert log =~ "[debug] Zone: purchase refused (0x203): no open merchant in range, peer flow-test"

    state = open!(map, state, "RouSmithJames")
    {%{sent: [%ItemBuyAck{code: 0x203}]}, log} = buy(state, 751)
    assert log =~ "purchase refused (0x203): too expensive"

    {%{sent: [%ItemBuyAck{code: 0x203}]}, log} = buy(state, 3500)
    assert log =~ "purchase refused (0x203): item 3500 is not on the shop list"

    move(map, state.presence.handle, 5680, 10_000)
    {%{sent: [%ItemBuyAck{code: 0x203}]}, log} = buy(state, 0)
    assert log =~ "purchase refused (0x203): no open merchant in range"
    assert Factory.cen(id) == 50
  end

  test "an open NPC that is not a merchant answers 0x203", %{map: map} = t do
    {id, state} = in_world!(t, @smiths, %{money: 100_000})
    state = open!(map, state, "RouSmithJames")
    {:open, open} = state.npc
    state = %{state | npc: {:open, %{open | role: :storage}}}

    {%{sent: [%ItemBuyAck{code: 0x203}], closed?: false}, log} = buy(state, 751)
    assert log =~ "[debug] Zone: purchase refused (0x203): no open merchant in range, peer flow-test"
    assert Factory.cen(id) == 100_000
  end

  test "a full inventory answers 0x20A", %{map: map} = t do
    {_id, state} = in_world!(t, @smiths, %{money: 1000}, for(slot <- 0..47, do: {slot, 3000, 1}))
    state = open!(map, state, "RouSmithJames")
    {%{sent: [%ItemBuyAck{code: 0x20A}]}, log} = buy(state, 751)
    assert log =~ "purchase refused (0x20A): inventory full"
  end

  test "sell whole and part at Pey", %{map: map} = t do
    {id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}, {1, 3000, 1}])
    state = open!(map, state, "RouItemMctPey")

    {%{sent: sent, state: state}, _log} = sell(state, 0, 3)

    assert [
             %CharCenchangeCmd{cen: 1018},
             %ItemCellchangeCmd{location: 0x2400, item: item},
             %ItemSellItemInsertCmd{handle: 0, item_id: 3500, attr: <<3, 0::800>>},
             %ItemSellAck{code: 0x381}
           ] = sent

    assert item == <<3500::little-16, 5>>
    assert {:ok, %Instance{lot: 5, attr: %ItemAttr.Lot{lot: 5}}} = Items.fetch(state.items, 9, 0)

    {%{sent: sent, state: state}, _log} = sell(state, 1, 1)

    assert [
             %CharCenchangeCmd{cen: 1021},
             %ItemCellchangeCmd{location: 0x2401, item: <<0xFF, 0xFF>>},
             %ItemSellItemInsertCmd{handle: 1, item_id: 3000},
             %ItemSellAck{code: 0x381}
           ] = sent

    assert Items.fetch(state.items, 9, 1) == {:error, :empty}
    assert state.items.cen == 1021

    assert Factory.cen(id) == 1021
    assert Factory.item_instances({:character, id}) == [{9, 0, 3500, 5}]
  end

  test "sales refused: no open NPC (Z04-B1), out of range, an empty cell, a ring", %{map: map} = t do
    {_id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}, {1, 2257, 1}])
    {%{sent: [%ItemSellAck{code: 0x382}]}, log} = sell(state, 0, 1)
    assert log =~ "[debug] Zone: sale refused (0x382): no open merchant, peer flow-test"

    state = open!(map, state, "RouItemMctPey")
    {%{sent: [%ItemSellAck{code: 0x383}]}, _log} = sell(state, 5, 1)
    {%{sent: [%ItemSellAck{code: 0x38F}]}, log} = sell(state, 1, 1)
    assert log =~ "sale refused (0x38F): item 2257 may not be sold"

    move(map, state.presence.handle, 6992, 8000)
    {%{sent: [%ItemSellAck{code: 0x382}]}, log} = sell(state, 0, 1)
    assert log =~ "sale refused (0x382): open merchant out of range"
  end

  test "a purchase the database cannot write answers 0x206 and stays open", %{map: map} = t do
    {id, state} = in_world!(t, @smiths, %{money: 1000})
    state = open!(map, state, "RouSmithJames")
    table_off()

    {%{sent: [%ItemBuyAck{code: 0x206}], closed?: false, state: after_buy}, log} = buy(state, 0)
    rename_back()

    assert after_buy == state

    assert count(log, ~r/\[error\] Zone: purchase failed: character #{id}, item 0, database failure, peer flow-test/) ==
             1

    assert count(log, ~r/\[error\] Zone:/) == 1
    assert Factory.cen(id) == 1000
    assert Factory.item_instances({:character, id}) == []
  end

  test "a mismatch of the stored state closes the connection, for a purchase and a sale", %{map: map} = t do
    {id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}])
    state = open!(map, state, "RouItemMctPey")
    Persistence.Repo.active().update_all(Character, set: [money: 5])

    {%{sent: [], closed?: true}, log} = buy(state, pey_good().id)

    assert log =~
             "[error] Zone: connection closed: purchase failed: character #{id}, item #{pey_good().id}, the item state differs from the database"

    {%{sent: [], closed?: true}, log} = sell(state, 0, 1)

    assert log =~
             "[error] Zone: connection closed: sale failed: character #{id}, item 3500, the item state differs from the database"

    assert Factory.item_instances({:character, id}) == [{9, 0, 3500, 8}]
  end

  test "a sale the database cannot write closes the connection", %{map: map} = t do
    {id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}])
    state = open!(map, state, "RouItemMctPey")
    table_off()
    {%{sent: [], closed?: true}, log} = sell(state, 0, 1)
    rename_back()

    assert count(log, ~r/\[error\] Zone: connection closed: sale failed: character #{id}, item 3500, database failure/) ==
             1

    assert Factory.cen(id) == 1000
  end

  test "a dead map instance closes with map instance lost", %{map: map} = t do
    {_id, state} = in_world!(t, @smiths, %{money: 1000})
    state = open!(map, state, "RouSmithJames")
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    dead = %{state | presence: %{state.presence | map: pid}}

    {%{sent: [], closed?: true}, log} = buy(dead, 751)
    assert log =~ "[warning] Zone: connection closed: map instance lost, peer flow-test"
  end

  test "result/2 with hand-built results" do
    items = items([instance(0, 3500, 8)], 1000)
    state = %Zone.Handler{checksums: [], step: :in_world, items: items}
    {:ok, stack} = Items.fetch(items, 9, 0)

    assert {^state, [{:log, :debug, "purchase refused (0x20D): x"}, {:send, %ItemBuyAck{code: 0x20D}}]} =
             ShopTrade.result(state, {:refused, :buy, 0x20D, "x"})

    assert {^state, [{:log, :debug, "sale refused (0x38F): y"}, {:send, %ItemSellAck{code: 0x38F}}]} =
             ShopTrade.result(state, {:refused, :sell, 0x38F, "y"})

    attr = %{ItemAttr.default(:weapon) | option_flag: 1}
    purchase = %{item_id: 751, lot: 1, cen: 931, target: {:new, 4, attr}}

    {bought, [_cen, {:send, cell}, {:send, %ItemBuyAck{code: 0x201}}]} =
      ShopTrade.result(state, {:bought, purchase, 77})

    assert {:ok, %Instance{key: 77, slot: 4, attr: ^attr}} = Items.fetch(bought.items, 9, 4)
    assert cell == Items.cell_change({9, 4}, {9, 4}, elem(Items.fetch(bought.items, 9, 4), 1))

    purchase = %{item_id: 3500, lot: 2, cen: 990, target: {:stack, stack}}
    {stacked, [{:send, %CharCenchangeCmd{cen: 990}} | _]} = ShopTrade.result(state, {:bought, purchase, stack.key})
    assert {:ok, %Instance{lot: 10}} = Items.fetch(stacked.items, 9, 0)

    {sold, _} = ShopTrade.result(state, {:sold, %{instance: stack, lot: 8, cen: 1048}})
    assert {Items.fetch(sold.items, 9, 0), sold.items.cen} == {{:error, :empty}, 1048}

    assert {^state,
            [
              {:log, :error, "purchase failed: character 2, item 0, database failure"},
              {:send, %ItemBuyAck{code: 0x206}}
            ]} =
             ShopTrade.result(state, {:failed, :buy, :database, 0})

    assert {^state,
            [{:close, :error, "purchase failed: character 2, item 0, the item state differs from the database"}]} =
             ShopTrade.result(state, {:failed, :buy, :mismatch, 0})

    assert {^state, [{:close, :error, "sale failed: character 2, item 0, database failure"}]} =
             ShopTrade.result(state, {:failed, :sell, :database, 0})

    assert {^state, [{:close, :error, "sale failed: character 2, item 0, the item state differs from the database"}]} =
             ShopTrade.result(state, {:failed, :sell, :mismatch, 0})
  end
end
