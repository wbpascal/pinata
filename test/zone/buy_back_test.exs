defmodule Zone.BuyBackTest do
  # The buy-back flow (Zone.BuyBack): the pure decisions and the list, then the flow called directly. The test process
  # is the connection, a map instance RouN of world 200 with the real block data and NPCs, TestFlow runs the effects.
  # No sockets (docs/technical/flow-modules.md, "Testing a flow"); the end-to-end tests are test/buy_back_test.exs.
  use ExUnit.Case, async: false

  alias Proto.Packets.ActEndoftradeCmd
  alias Proto.Packets.ActNpcclickCmd
  alias Proto.Packets.ActNpcmenuopenAck
  alias Proto.Packets.CharCenchangeCmd
  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemBuyReq
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemRepurchaseAck
  alias Proto.Packets.ItemRepurchaseReq
  alias Proto.Packets.ItemSellItemDeleteCmd
  alias Proto.Packets.ItemSellItemInsertCmd
  alias Proto.Packets.ItemSellItemListCmd
  alias Proto.Packets.ItemSellReq
  alias Zone.BuyBack
  alias Zone.Items
  alias Zone.Items.Instance
  alias Zone.ShopTrade

  @moduletag capture_log: true

  @smiths {5680, 8680}
  @pey {6992, 6600}
  @julia {7305, 9050}
  @ruby {6307, 7100}

  @owner %{world_id: 0, account_id: 1, character_id: 2}

  # -- the pure decisions

  defp info(id) do
    {:ok, info} = GameData.fetch(GameData.ItemInfo, id)
    info
  end

  defp instance(slot, item_id, lot) do
    attr = item_id |> info() |> Map.fetch!(:class) |> ItemAttr.default() |> lot_attr(lot)
    %Instance{key: 100 + slot, box: 9, slot: slot, item_id: item_id, lot: lot, upgrade: 0, expires_at: nil, attr: attr}
  end

  defp lot_attr(%ItemAttr.Lot{} = attr, lot), do: %{attr | lot: lot}
  defp lot_attr(attr, _lot), do: attr

  defp items(instances, cen) do
    initial = Items.new(@owner, %{cen: cen, hp_stones: 0, sp_stones: 0, instances: []})
    Enum.reduce(instances, initial, &Items.put(&2, &1))
  end

  defp full(items), do: Enum.reduce(0..47, items, &Items.put(&2, instance(&1, 751, 1)))

  defp entry(handle, instance, keeps_key? \\ true), do: %{handle: handle, instance: instance, keeps_key?: keeps_key?}

  defp list(entries), do: %{next: length(entries), entries: entries}

  # an entry of 2 of item 3500 (SellPrice 6, MaxLot 50) with the handle 0
  defp base do
    lookup = %{item: &item_row/1}

    facts = %{
      stance: 1,
      level: 1,
      npc: :keeps_list,
      in_range?: true,
      items: items([], 1000),
      list: list([entry(0, instance(5, 3500, 2))]),
      handle: 0
    }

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

  # the checks in their order: code, reason, how to break it
  defp rows do
    [
      {0x3669, "wrong mode", &facts(&1, %{stance: 3})},
      {0x3669, "no open NPC", &facts(&1, %{npc: :none})},
      {0x3671, "the open NPC keeps no buy-back list", &facts(&1, %{npc: :no_list})},
      {0x3669, "open merchant out of range", &facts(&1, %{in_range?: false})},
      {0x366A, "no entry 9", &facts(&1, %{handle: 9})},
      {0x366A, "entry 0 holds an unknown item", fn {f, l} -> {f, %{l | item: fn _id -> :error end}} end},
      {0x366B, "item 3500 needs level 20", &item_change(&1, buy_demand_lv: 20)},
      {0x366C, "not enough cen", &facts(&1, %{items: items([], 11)})},
      {0x366D, "inventory full", &facts(&1, %{items: full(items([], 1000))})}
    ]
  end

  defp decide({f, l}), do: BuyBack.decide(f, l)

  describe "decide/2" do
    test "the base facts succeed: two of 3500 for 12 cen into the first empty cell" do
      assert {:ok, %{price: 12, cen: 988, target: {:new, 0}, entry: %{handle: 0}}} = decide(base())
      assert {:ok, %{price: 12}} = BuyBack.decide(elem(base(), 0))
    end

    test "each check alone" do
      for {{code, reason, break}, i} <- Enum.with_index(rows()) do
        assert decide(break.(base())) == {:refuse, code, reason}, "row #{i + 1}"
      end
    end

    test "the order: a check broken together with every later one still answers" do
      all = rows()

      for {{code, _reason, _break}, i} <- Enum.with_index(all) do
        broken = all |> Enum.drop(i) |> Enum.reverse() |> Enum.reduce(base(), fn {_c, _r, b}, s -> b.(s) end)
        assert {:refuse, ^code, _reason} = decide(broken), "row #{i + 1}"
      end
    end

    test "the price is SellPrice times the lot of the entry; the cen may be exactly the price" do
      assert {:ok, %{price: 12, cen: 0}} = decide(facts(base(), %{items: items([], 12)}))
    end

    test "a stackable entry goes onto the first stack with room, else into the first empty cell" do
      {f, l} = base()
      low = instance(3, 3500, 48)
      high = instance(7, 3500, 1)
      assert {:ok, %{target: {:stack, ^low}}} = BuyBack.decide(%{f | items: items([high, low], 1000)}, l)

      full_stack = instance(3, 3500, 49)
      assert {:ok, %{target: {:new, 0}}} = BuyBack.decide(%{f | items: items([full_stack], 1000)}, l)
      assert {:ok, %{target: {:stack, ^high}}} = BuyBack.decide(%{f | items: items([full_stack, high], 1000)}, l)
    end

    test "an entry that does not stack goes into the first empty cell, even beside an equal item" do
      sword = instance(5, 751, 1)
      same = instance(0, 751, 1)
      f = %{elem(base(), 0) | list: list([entry(0, sword)]), items: items([same], 1000)}
      assert {:ok, %{target: {:new, 1}}} = BuyBack.decide(f, %{item: &item_row/1})
    end

    test "a full inventory buys onto a stack with room" do
      {f, l} = base()
      room = full(items([], 1000)) |> Items.put(instance(4, 3500, 10))
      assert {:ok, %{target: {:stack, %Instance{slot: 4}}}} = BuyBack.decide(%{f | items: room}, l)
    end
  end

  # -- the list

  defp state(npc, buy_back \\ BuyBack.new()),
    do: %Zone.Handler{checksums: [], step: :in_world, items: items([], 1000), npc: npc, buy_back: buy_back}

  defp open(kind), do: {:open, %{handle: 1, mob_name: "X", role: {:merchant, kind}, at: {0, 0}}}

  describe "sold/3 and opened/2" do
    test "the handles count from 0; the entry holds the sold lot; 0x305C is 105 bytes" do
      stack = instance(1, 3500, 8)

      {state, [{:send, %ItemSellItemInsertCmd{handle: 0, item_id: 3500, attr: attr}}]} =
        BuyBack.sold(state(open(:item)), stack, 3)

      assert byte_size(attr) == 101
      assert <<3, 0::800>> = attr

      {state, [{:send, %ItemSellItemInsertCmd{handle: 1, item_id: 3500}}]} =
        BuyBack.sold(state, stack, 8)

      assert [%{handle: 0, keeps_key?: false, instance: %Instance{lot: 3, key: 101}}, %{handle: 1, keeps_key?: true}] =
               state.buy_back.entries

      assert state.buy_back.next == 2
    end

    test "the 43rd entry pushes the oldest out: 0x305D, then 0x305C" do
      state =
        Enum.reduce(1..42, state(open(:weapon)), fn _n, s -> elem(BuyBack.sold(s, instance(1, 3500, 1), 1), 0) end)

      assert length(state.buy_back.entries) == 42

      {state, effects} = BuyBack.sold(state, instance(1, 3500, 1), 1)

      assert [{:send, %ItemSellItemDeleteCmd{handle: 0}}, {:send, %ItemSellItemInsertCmd{handle: 42}}] = effects
      assert Enum.map(state.buy_back.entries, & &1.handle) == Enum.to_list(1..42)
    end

    test "the handle counter runs to 0xFFFE and starts at 0 again" do
      state = state(open(:item), %{next: 0xFFFE, entries: []})
      {state, [{:send, %ItemSellItemInsertCmd{handle: 0xFFFE}}]} = BuyBack.sold(state, instance(1, 3500, 1), 1)
      assert state.buy_back.next == 0
      {_state, [{:send, %ItemSellItemInsertCmd{handle: 0}}]} = BuyBack.sold(state, instance(1, 3500, 1), 1)
    end

    test "P02-B32: at a Skill or WeaponTitle merchant, or none, the entry is kept and nothing is sent" do
      for npc <- [open(:skill), open(:weapon_title), {:open, %{role: :soul_stone}}, :none] do
        {state, effects} = BuyBack.sold(state(npc), instance(1, 3500, 1), 1)
        assert effects == []
        assert [%{handle: 0}] = state.buy_back.entries
      end

      {state, effects} = BuyBack.sold(state(open(:skill), %{next: 0, entries: []}), instance(1, 3500, 1), 1)
      assert effects == []

      # opened/2: the window of an Item or Weapon shop is followed by the list; an empty list sends nothing
      assert [{:send, %ItemSellItemListCmd{count: 1, items: items}}] = BuyBack.opened(state, :item)
      assert <<5, 0, 0, 0xAC, 0x0D, 1>> = items
      assert [{:send, %ItemSellItemListCmd{count: 1}}] = BuyBack.opened(state, :weapon)
      assert BuyBack.opened(state, :skill) == []
      assert BuyBack.opened(state, :weapon_title) == []
      assert BuyBack.opened(state(:none), :item) == []
    end

    test "0x305B holds every entry in list order" do
      {state, _} = BuyBack.sold(state(open(:item)), instance(1, 3500, 5), 5)
      {state, _} = BuyBack.sold(state, instance(2, 3000, 1), 1)
      assert [{:send, %ItemSellItemListCmd{count: 2, items: bytes}}] = BuyBack.opened(state, :item)
      assert <<5, 0, 0, 0xAC, 0x0D, 5, rest::binary>> = bytes
      assert <<size, 1, 0, 0xB8, 0x0B, attr::binary>> = rest
      assert size == 4 + byte_size(attr)
    end

    test "result/2 of a refusal and of the failures" do
      s = state(:none)

      assert {^s, [{:log, :debug, "buy-back refused (0x366A): x"}, {:send, %ItemRepurchaseAck{error: 0x366A}}]} =
               BuyBack.result(s, {:refused, 0x366A, "x"})

      assert {^s, [{:close, :error, "buy-back failed: character 2, item 7, database failure"}]} =
               BuyBack.result(s, {:failed, :database, 7})

      assert {^s, [{:close, :error, "buy-back failed: character 2, item 7, the item state differs from the database"}]} =
               BuyBack.result(s, {:failed, :mismatch, 7})
    end
  end

  # -- the flow

  setup context do
    if context[:describe] in ["decide/2", "sold/3 and opened/2"] do
      :ok
    else
      :ok = TestSessions.empty_accounts()
      {:ok, uid} = Persistence.create_account("buyback", "pw")
      map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")

      on_exit(fn ->
        Application.put_env(:pinata, :game_log_enabled, true)
        rename_back()
      end)

      %{uid: uid, map: map}
    end
  end

  defp in_world!(%{uid: uid}, {x, y}, attrs, seeds \\ []) do
    c =
      Factory.character(
        uid,
        Map.merge(%{world_id: 200, name: "Back1", login_map: "RouN", login_x: x, login_y: y}, attrs)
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
      name: "Back1",
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {c.id, %Zone.Handler{checksums: [], step: :in_world, presence: p, session: self(), items: items}}
  end

  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp sell(state, slot, lot), do: run(fn -> ShopTrade.packet(state, %ItemSellReq{slot: slot, lot: lot}) end)
  defp buy(state, item_id, lot), do: run(fn -> ShopTrade.packet(state, %ItemBuyReq{item_id: item_id, lot: lot}) end)
  defp back(state, handle), do: run(fn -> BuyBack.packet(state, %ItemRepurchaseReq{handle: handle}) end)

  defp npc(map, mob_name), do: map |> :sys.get_state() |> Map.fetch!(:npcs) |> Enum.find(&(&1.row.mob_name == mob_name))

  defp move(map, handle, x, y),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | x: x, y: y}) end)

  defp stance(map, handle, stance),
    do: :sys.replace_state(map, fn state -> update_in(state.players[handle], &%{&1 | stance: stance}) end)

  # the shop of the merchant opened with a click and 0x201D {1}: the state and what was sent
  defp open!(map, state, mob_name) do
    {%{state: asked}, _log} =
      run(fn -> Zone.NpcMenu.packet(state, %ActNpcclickCmd{npc_handle: npc(map, mob_name).handle}) end)

    {%{state: %{npc: {:open, _}} = opened, sent: sent}, _log} =
      run(fn -> Zone.NpcMenu.packet(asked, %ActNpcmenuopenAck{ack: 1}) end)

    {opened, sent}
  end

  defp table_off, do: Persistence.Repo.active().query!("ALTER TABLE game_log RENAME TO game_log_off")

  defp rename_back do
    repo = Persistence.Repo.active()
    off? = match?({:ok, _}, repo.query("SELECT 1 FROM game_log_off"))
    if off?, do: repo.query!("ALTER TABLE game_log_off RENAME TO game_log")
  end

  defp key_of(id, slot) do
    import Ecto.Query

    Persistence.Repo.active().one!(
      from(i in Persistence.ItemInstance, where: i.character_id == ^id and i.slot == ^slot, select: i.id)
    )
  end

  # a sold stack at Pey: sell 3 of 8 (handle 0) and the other 5 (handle 1)
  defp sold_at_pey!(t, map) do
    {id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}])
    {state, _sent} = open!(map, state, "RouItemMctPey")
    {%{state: state}, _log} = sell(state, 0, 3)
    {%{state: state}, _log} = sell(state, 0, 5)
    {id, state}
  end

  test "buy back both entries: the first into the empty cell under a new key, the second merged", %{map: map} = t do
    {id, state} = sold_at_pey!(t, map)
    assert [%{handle: 0, keeps_key?: false}, %{handle: 1, keeps_key?: true}] = state.buy_back.entries
    assert Factory.item_instances({:character, id}) == []

    {%{sent: sent, state: state, closed?: false}, log} = back(state, 1)

    assert [
             %CharCenchangeCmd{cen: cen},
             %ItemCellchangeCmd{location: 0x2400, exchange: 0x2400, item: <<3500::little-16, 5>>},
             %ItemSellItemDeleteCmd{handle: 1},
             %ItemRepurchaseAck{error: 0x3668}
           ] = sent

    assert cen == 1048 - 30
    assert log == ""
    assert [%{handle: 0}] = state.buy_back.entries

    {%{sent: [_, %ItemCellchangeCmd{item: item}, %ItemSellItemDeleteCmd{handle: 0}, _], state: state}, _log} =
      back(state, 0)

    assert item == <<3500::little-16, 8>>
    assert state.buy_back.entries == []
    assert state.items.cen == 1048 - 30 - 18
    assert Factory.cen(id) == state.items.cen
    assert Factory.item_instances({:character, id}) == [{9, 0, 3500, 8}]
  end

  test "an entry of a whole sale returns under its old key", %{map: map} = t do
    {id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}, {1, 3000, 1}])
    old = key_of(id, 1)
    {state, _sent} = open!(map, state, "RouItemMctPey")
    {%{state: state}, _log} = sell(state, 1, 1)
    assert [%{keeps_key?: true}] = state.buy_back.entries
    {%{state: state, closed?: false}, _log} = back(state, 0)

    assert {:ok, %Instance{key: ^old, slot: 1, item_id: 3000}} = Items.fetch(state.items, 9, 1)
    assert key_of(id, 1) == old
    assert Factory.item_instances({:character, id}) == [{9, 0, 3500, 8}, {9, 1, 3000, 1}]
  end

  test "a part-sale entry with no stack room goes into an empty cell under a new key (assumption 1)",
       %{map: map} = t do
    good = info(8000)
    {:cen, price} = Zone.Shop.price(good)
    assert {good.class, good.max_lot, good.sell_price > 0} == {:upsource, 10, true}
    {id, state} = in_world!(t, @pey, %{money: 100_000}, [{0, 8000, 10}])
    key = key_of(id, 0)
    {state, _sent} = open!(map, state, "RouItemMctPey")

    {%{state: state}, _log} = sell(state, 0, 1)
    {%{state: state}, _log} = buy(state, 8000, 1)
    assert {:ok, %Instance{lot: 10, key: ^key}} = Items.fetch(state.items, 9, 0)
    assert state.items.cen == 100_000 + good.sell_price - price

    {%{state: state, closed?: false, sent: sent}, _log} = back(state, 0)

    assert [
             _cen,
             %ItemCellchangeCmd{location: 0x2401},
             %ItemSellItemDeleteCmd{handle: 0},
             %ItemRepurchaseAck{error: 0x3668}
           ] =
             sent

    assert {:ok, %Instance{key: new, lot: 1, slot: 1}} = Items.fetch(state.items, 9, 1)
    assert new != key
    assert key_of(id, 1) == new
    assert Factory.item_instances({:character, id}) == [{9, 0, 8000, 10}, {9, 1, 8000, 1}]
  end

  test "the 43rd sale: 0x305D of the oldest, then 0x305C, between 0x3001 and 0x3005", %{map: map} = t do
    {_id, state} = in_world!(t, @pey, %{money: 0}, [{0, 3500, 43}])
    {state, _sent} = open!(map, state, "RouItemMctPey")

    state =
      Enum.reduce(1..42, state, fn _n, s ->
        {%{state: s, closed?: false}, _log} = sell(s, 0, 1)
        s
      end)

    {%{sent: sent, state: state}, _log} = sell(state, 0, 1)

    assert [
             %CharCenchangeCmd{},
             %ItemCellchangeCmd{},
             %ItemSellItemDeleteCmd{handle: 0},
             %ItemSellItemInsertCmd{handle: 42, item_id: 3500},
             %Proto.Packets.ItemSellAck{code: 0x381}
           ] = sent

    assert Enum.map(state.buy_back.entries, & &1.handle) == Enum.to_list(1..42)
    {%{sent: [%ItemRepurchaseAck{error: 0x366A}]}, log} = back(state, 0)
    assert log =~ "[debug] Zone: buy-back refused (0x366A): no entry 0, peer flow-test"
  end

  test "P02-B32 at a WeaponTitle merchant: no 0x305C, the entry is in the list; a later Weapon shop opens with 0x305B",
       %{map: map} = t do
    # Zach (RouN) is a WeaponTitle merchant within reach of the smiths' point
    {_id, state} = in_world!(t, @smiths, %{money: 0}, [{0, 3500, 8}])
    {state, [window]} = open!(map, state, "RouWeaponTitleMctZach")
    assert %Proto.Packets.MenuShopopentableItemCmd{} = window
    {%{sent: sent, state: state}, _log} = sell(state, 0, 8)
    assert [%CharCenchangeCmd{}, %ItemCellchangeCmd{}, %Proto.Packets.ItemSellAck{code: 0x381}] = sent
    assert [%{handle: 0}] = state.buy_back.entries

    %{state: state} = TestFlow.run(Zone.NpcMenu.packet(state, %ActEndoftradeCmd{}))
    {_state, sent} = open!(map, state, "RouSmithJames")
    assert [%Proto.Packets.MenuShopopentableWeaponCmd{}, %ItemSellItemListCmd{count: 1}] = sent
  end

  test "P02-B32 at a Skill merchant: no 0x305C, the entry is in the list; its window has no 0x305B", %{map: map} = t do
    # Rubi (RouN) is a Skill merchant
    {_id, state} = in_world!(t, @ruby, %{money: 0}, [{0, 3500, 8}])
    {state, [window]} = open!(map, state, "RouSkillRubi")
    assert %Proto.Packets.MenuShopopentableSkillCmd{} = window
    {%{sent: sent, state: state}, _log} = sell(state, 0, 8)
    assert [%CharCenchangeCmd{}, %ItemCellchangeCmd{}, %Proto.Packets.ItemSellAck{code: 0x381}] = sent
    assert [%{handle: 0}] = state.buy_back.entries

    %{state: state} = TestFlow.run(Zone.NpcMenu.packet(state, %ActEndoftradeCmd{}))
    {_state, [%Proto.Packets.MenuShopopentableSkillCmd{}]} = open!(map, state, "RouSkillRubi")
  end

  test "an empty list sends no 0x305B", %{map: map} = t do
    {_id, state} = in_world!(t, @smiths, %{money: 0})
    {_state, sent} = open!(map, state, "RouSmithJames")
    assert [%Proto.Packets.MenuShopopentableWeaponCmd{}] = sent
  end

  test "refusals of the flow: wrong mode, out of range, no open NPC, no list, a lost entry", %{map: map} = t do
    {id, state} = in_world!(t, @pey, %{money: 1000}, [{0, 3500, 8}])
    {open, _sent} = open!(map, state, "RouItemMctPey")
    {%{state: sold}, _log} = sell(open, 0, 8)

    {%{sent: [%ItemRepurchaseAck{error: 0x3669}], state: after_refusal, closed?: false}, log} =
      back(%{sold | npc: :none}, 0)

    assert log =~ "[debug] Zone: buy-back refused (0x3669): no open NPC, peer flow-test"
    assert after_refusal.buy_back == sold.buy_back

    {:open, o} = sold.npc
    {%{sent: [%ItemRepurchaseAck{error: 0x3671}]}, log} = back(%{sold | npc: {:open, %{o | role: :soul_stone}}}, 0)
    assert log =~ "[debug] Zone: buy-back refused (0x3671): the open NPC keeps no buy-back list, peer flow-test"

    {%{sent: [%ItemRepurchaseAck{error: 0x366A}]}, log} = back(sold, 7)
    assert log =~ "[debug] Zone: buy-back refused (0x366A): no entry 7, peer flow-test"

    stance(map, sold.presence.handle, 3)
    {%{sent: [%ItemRepurchaseAck{error: 0x3669}]}, log} = back(sold, 0)
    assert log =~ "[debug] Zone: buy-back refused (0x3669): wrong mode, peer flow-test"
    stance(map, sold.presence.handle, 1)

    move(map, sold.presence.handle, 6992, 8000)
    {%{sent: [%ItemRepurchaseAck{error: 0x3669}]}, log} = back(sold, 0)
    assert log =~ "[debug] Zone: buy-back refused (0x3669): open merchant out of range, peer flow-test"

    assert Factory.item_instances({:character, id}) == []
  end

  test "a buy-back the database cannot write closes the connection", %{map: map} = t do
    {id, state} = sold_at_pey!(t, map)
    table_off()
    {%{sent: [], closed?: true}, log} = back(state, 0)
    rename_back()

    assert log =~
             "[error] Zone: connection closed: buy-back failed: character #{id}, item 3500, database failure, peer flow-test"

    assert Factory.item_instances({:character, id}) == []
  end

  test "a mismatch of the stored state closes the connection", %{map: map} = t do
    {id, state} = sold_at_pey!(t, map)
    Persistence.Repo.active().update_all(Persistence.Character, set: [money: 5])
    {%{sent: [], closed?: true}, log} = back(state, 0)

    assert log =~
             "[error] Zone: connection closed: buy-back failed: character #{id}, item 3500, the item state differs from the database, peer flow-test"

    assert Factory.item_instances({:character, id}) == []
  end

  test "a dead map instance closes with map instance lost", %{map: map} = t do
    {_id, state} = sold_at_pey!(t, map)
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    dead = %{state | presence: %{state.presence | map: pid}}

    {%{sent: [], closed?: true}, log} = back(dead, 0)
    assert log =~ "[warning] Zone: connection closed: map instance lost, peer flow-test"
  end

  test "the soul stone window keeps no list: 0x3671", %{map: map} = t do
    {id, state} = in_world!(t, @julia, %{money: 1000, class: 1, level: 40}, [{0, 3500, 8}])

    {asked, _sent} = open!(map, state, "RouSoulMctJulia")
    assert {:open, %{role: :soul_stone}} = asked.npc

    {%{sent: [%ItemRepurchaseAck{error: 0x3671}], closed?: false}, log} = back(asked, 0)
    assert log =~ "buy-back refused (0x3671): the open NPC keeps no buy-back list"
    assert Factory.item_instances({:character, id}) == [{9, 0, 3500, 8}]
  end
end
