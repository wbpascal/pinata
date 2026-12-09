defmodule Zone.EquipTest do
  # The equipment flow (Zone.Equip) called directly: the test process is the connection, a map instance RouN of
  # world 200, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.ItemAttr
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemEquipAck
  alias Proto.Packets.ItemEquipchangeCmd
  alias Proto.Packets.ItemEquipReq
  alias Proto.Packets.ItemRingequipReq
  alias Proto.Packets.ItemUnequipReq

  @moduletag capture_log: true

  # 2016 rows (pinned by the first test): ShortSword (weapon, slot 12, WeaponType 1, UseClass 2 = classes 1 to 5),
  # TwoHandAxe (slot 12, two-handed, WeaponType 4, DemandLv 40, UseClass 3 = classes 2 to 5, covers slot 10),
  # WoodenShield (slot 10), ShortBow (slot 10, covers 12), StrBronzeRing (rings, DemandLv 5), a potion (no slot),
  # FloraSword01 (skin weapon, slot 13, one-handed, WeaponType 1), ConstellationClaw00 (skin weapon, slot 13,
  # two-handed, WeaponType 18), X_FShield (skin shield, slot 29), DegroArmor (armor, PutOnBelonged, DemandLv 110,
  # class 4 only).
  @sword 250
  @axe 352
  @shield 200
  @bow 1250
  @ring 2000
  @potion 3500
  @skin_sword 47_582
  @skin_claw 47_154
  @skin_shield 729
  @belonged 52_022
  @no_row 65_535

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("equip", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character with the items (`{box, slot, item_id, lot}` or with the attribute bytes), entered and in the world.
  defp in_world!(%{uid: uid}, items, attrs \\ %{}) do
    attrs = Map.merge(%{world_id: 200, name: "Equip1", hp: 633, sp: 738, level: 33, class: 1}, attrs)
    c = Factory.character(uid, attrs)

    for seed <- items do
      {box, slot, item_id, lot, attr} =
        case seed do
          {box, slot, item_id, lot} -> {box, slot, item_id, lot, nil}
          {_box, _slot, _item_id, _lot, _attr} = full -> full
        end

      :stored =
        Factory.item_instance(%{
          owner: {:character, c.id},
          box: box,
          slot: slot,
          item_id: item_id,
          lot: lot,
          attr: attr
        })
    end

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: attrs.name,
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = loaded} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, items: loaded, session: self()}}
  end

  defp run(packet_fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(packet_fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp request(state, packet), do: run(fn -> Zone.Equip.packet(state, packet) end)
  defp equip(state, slot), do: request(state, %ItemEquipReq{slot: slot})
  defp ring(state, slot, equip), do: request(state, %ItemRingequipReq{slot: slot, equip: equip})
  defp unequip(state, equip, slot), do: request(state, %ItemUnequipReq{equip: equip, slot: slot})

  defp hex(packet), do: packet |> Proto.encode() |> Base.encode16(case: :lower)
  defp names(sent), do: Enum.map(sent, &(&1.__struct__ |> Module.split() |> List.last()))
  defp stored(p), do: Factory.item_instances({:character, p.character_id})
  defp live(map, %Zone.Presence{handle: h}), do: Map.fetch!(:sys.get_state(map).players, h)

  defp worn(map, p), do: map |> live(p) |> Map.fetch!(:equipment) |> Persistence.Equipment.worn()

  # the item state of the run against a fresh read of the database
  defp assert_state_stored!(%{uid: uid}, p, state) do
    assert {:ok, fresh} = Zone.Items.load(p.world_no, uid, p.character_id)
    assert state.items.cells == fresh.cells
  end

  defp game_log,
    do:
      Persistence.Repo.active().all(
        from(g in Persistence.GameLog, where: g.type != "world_entered", order_by: g.id, select: g.type)
      )

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  defp attr(item_class, fields) do
    {:ok, bytes} = ItemAttr.encode(struct!(ItemAttr.default(item_class), fields))
    bytes
  end

  # a second one-handed WeaponType 1 weapon of slot 21 for the characters of the tests
  defp other_sword do
    GameData.all(GameData.ItemInfo)
    |> Enum.find(fn i ->
      i.id != @sword and i.class == :weapon and i.weapon_type == 1 and i.two_hand == 0 and i.use_class == 2 and
        i.demand_lv <= 33 and match?({:ok, {_i, %{iset_index: 21}}}, GameData.item(i.id))
    end)
    |> Map.fetch!(:id)
  end

  # the first class that may use the item
  defp class_of(item_id) do
    {:ok, {info, _server}} = GameData.item(item_id)
    {:ok, row} = GameData.follow(info, :use_class)
    Enum.find(1..27, &GameData.UseClassTypeInfo.allows?(row, &1))
  end

  # -- tests

  test "the data" do
    assert {:ok, {%{weapon_type: 1, two_hand: 0, use_class: 2}, %{iset_index: 21}}} = GameData.item(@sword)
    assert {:ok, {%{weapon_type: 4, two_hand: 1, demand_lv: 40}, %{iset_index: 22}}} = GameData.item(@axe)
    assert {:ok, {%{class: :shield}, %{iset_index: 19}}} = GameData.item(@shield)
    assert {:ok, {%{two_hand: 1, weapon_type: 2}, %{iset_index: 23}}} = GameData.item(@bow)
    assert {:ok, {%{class: :amulet, demand_lv: 5}, %{iset_index: 18}}} = GameData.item(@ring)
    assert {:ok, {%{class: :bytelot}, %{iset_index: 0}}} = GameData.item(@potion)
    assert {:ok, {%{class: :cosweapon, weapon_type: 1, two_hand: 0}, _}} = GameData.item(@skin_sword)
    assert {:ok, {%{class: :cosweapon, weapon_type: 18, two_hand: 1}, _}} = GameData.item(@skin_claw)
    # its UseClass row allows the classes 21 to 25, its DemandLv is 1
    assert {:ok, {%{demand_lv: 1} = claw, _}} = GameData.item(@skin_claw)
    assert {:ok, claw_classes} = GameData.follow(claw, :use_class)
    assert GameData.UseClassTypeInfo.allows?(claw_classes, 21)
    assert {:ok, {%{class: :cosshield}, %{iset_index: 32}}} = GameData.item(@skin_shield)
    assert {:ok, {%{class: :armor, bt_inx: 9, demand_lv: 110, use_class: 6}, _}} = GameData.item(@belonged)
    assert GameData.item(@no_row) == :error
    assert other_sword() != @sword
  end

  describe "success" do
    test "equip into an empty slot: 0x3002, 0x3001, 0x3011 {0x281}; stored, state, look and game log",
         %{map: map} = t do
      {p, state} = in_world!(t, [{9, 0, @sword, 1}])
      {%{sent: sent, state: after_state, closed?: false}, log} = equip(state, 0)

      assert [
               %ItemEquipchangeCmd{location: 12, exchange: 0x2400},
               %ItemCellchangeCmd{location: 0x2400, exchange: 0x200C, item: <<0xFFFF::little-16>>},
               %ItemEquipAck{error: 0x281}
             ] = sent

      assert hex(List.last(sent)) == "11308102"
      assert log == ""
      assert stored(p) == [{8, 12, @sword, 1}]
      assert_state_stored!(t, p, after_state)
      assert [%{slot: 12, item_id: @sword}] = worn(map, p)
      assert game_log() == ["item_moved"]
    end

    test "a piece in the slot is replaced: it lands in the cell of the item", %{map: map} = t do
      second = other_sword()
      {p, state} = in_world!(t, [{8, 12, second, 1}, {9, 3, @sword, 1}])
      {%{sent: sent, state: after_state}, _log} = equip(state, 3)

      assert [
               %ItemEquipchangeCmd{location: 12, exchange: 0x2403},
               %ItemCellchangeCmd{location: 0x2403, exchange: 0x200C},
               %ItemEquipAck{error: 0x281}
             ] = sent

      assert {:ok, %{item_id: ^second}} = Zone.Items.fetch(after_state.items, 9, 3)
      assert stored(p) == [{8, 12, @sword, 1}, {9, 3, second, 1}]
      assert_state_stored!(t, p, after_state)
      assert [%{slot: 12, item_id: @sword}] = worn(map, p)
      assert game_log() == ["item_moved", "item_moved"]
    end

    test "a two-hander takes weapon and shield off: 0x3001, 0x3002, 0x3002, 0x3001, 0x3011", %{map: map} = t do
      {p, state} = in_world!(t, [{8, 10, @shield, 1}, {8, 12, @sword, 1}, {9, 2, @axe, 1}], %{class: 2, level: 40})
      {%{sent: sent, state: after_state}, _log} = equip(state, 2)

      assert [
               %ItemCellchangeCmd{location: 0x2400, exchange: 0x200A},
               %ItemEquipchangeCmd{location: 10, exchange: 0x2400, item: <<0xFFFF::little-16>>},
               %ItemEquipchangeCmd{location: 12, exchange: 0x2402},
               %ItemCellchangeCmd{location: 0x2402, exchange: 0x200C},
               %ItemEquipAck{error: 0x281}
             ] = sent

      assert stored(p) == [{8, 12, @axe, 1}, {9, 0, @shield, 1}, {9, 2, @sword, 1}]
      assert_state_stored!(t, p, after_state)
      assert [%{slot: 12, item_id: @axe}] = worn(map, p)
      assert game_log() == ["item_moved", "item_moved", "item_moved"]
    end

    test "a shield with a two-hander worn: the axe comes off (the scan of the worn pieces)", %{map: map} = t do
      {p, state} = in_world!(t, [{8, 12, @axe, 1}, {9, 0, @shield, 1}], %{class: 2, level: 40})
      {%{sent: sent, state: after_state}, _log} = equip(state, 0)

      assert [
               %ItemCellchangeCmd{location: 0x2401, exchange: 0x200C},
               %ItemEquipchangeCmd{location: 12, exchange: 0x2401, item: <<0xFFFF::little-16>>},
               %ItemEquipchangeCmd{location: 10, exchange: 0x2400},
               %ItemCellchangeCmd{location: 0x2400, exchange: 0x200A, item: <<0xFFFF::little-16>>},
               %ItemEquipAck{error: 0x281}
             ] = sent

      assert stored(p) == [{8, 10, @shield, 1}, {9, 1, @axe, 1}]
      assert_state_stored!(t, p, after_state)
      assert [%{slot: 10, item_id: @shield}] = worn(map, p)
    end

    test "the bow covers slot 12: the sword comes off", t do
      {p, state} = in_world!(t, [{8, 12, @sword, 1}, {9, 0, @bow, 1}], %{class: class_of(@bow)})
      {%{sent: sent, state: after_state}, _log} = equip(state, 0)
      assert names(sent) == ~w(ItemCellchangeCmd ItemEquipchangeCmd ItemEquipchangeCmd ItemCellchangeCmd ItemEquipAck)
      assert stored(p) == [{8, 10, @bow, 1}, {9, 1, @sword, 1}]
      assert_state_stored!(t, p, after_state)
    end

    test "a skin weapon of the same weapon type passes the skin rule", t do
      {p, state} = in_world!(t, [{8, 13, @skin_sword, 1}, {9, 0, @sword, 1}])
      {%{sent: [_, _, %ItemEquipAck{error: 0x281}]}, _log} = equip(state, 0)
      assert stored(p) == [{8, 12, @sword, 1}, {8, 13, @skin_sword, 1}]
    end

    test "0x3010 puts a ring on the finger the client named", %{map: map} = t do
      {p, state} = in_world!(t, [{9, 0, @ring, 1}])
      {%{sent: sent, state: after_state}, _log} = ring(state, 0, 16)

      assert [%ItemEquipchangeCmd{location: 16}, %ItemCellchangeCmd{location: 0x2400, exchange: 0x2010}, ack] = sent
      assert ack == %ItemEquipAck{error: 0x281}
      assert stored(p) == [{8, 16, @ring, 1}]
      assert_state_stored!(t, p, after_state)
      assert [%{slot: 16, item_id: @ring}] = worn(map, p)
    end

    test "0x3010 onto a ring replaces it", t do
      {p, state} = in_world!(t, [{8, 16, @ring, 1}, {9, 0, @ring, 1}])
      {%{sent: sent, state: after_state}, _log} = ring(state, 0, 16)
      assert names(sent) == ~w(ItemEquipchangeCmd ItemCellchangeCmd ItemEquipAck)
      assert stored(p) == [{8, 16, @ring, 1}, {9, 0, @ring, 1}]
      assert_state_stored!(t, p, after_state)
      assert game_log() == ["item_moved", "item_moved"]
    end

    test "0x300F of a ring takes the first empty finger", t do
      {p, state} = in_world!(t, [{8, 15, @ring, 1}, {9, 0, @ring, 1}])
      {%{sent: [%ItemEquipchangeCmd{location: 16} | _]}, _log} = equip(state, 0)
      assert stored(p) == [{8, 15, @ring, 1}, {8, 16, @ring, 1}]
    end

    test "with both fingers worn 0x300F takes the first slot and replaces its ring", t do
      {_p, state} = in_world!(t, [{8, 15, @ring, 1}, {8, 16, @ring, 1}, {9, 0, @ring, 1}])

      assert {:ok, %{to: {8, 15}, replaced: %Zone.Items.Instance{slot: 15}}} =
               Zone.Equip.plan_equip(state.items, 33, 1, 0)
    end

    test "unequip: 0x3002, 0x3001 and the success answer 0x3011 {0x281} (Z05-B2 kept)", %{map: map} = t do
      {p, state} = in_world!(t, [{8, 12, @sword, 1}])
      {%{sent: sent, state: after_state}, log} = unequip(state, 12, 5)

      assert [
               %ItemEquipchangeCmd{location: 12, exchange: 0x2405, item: <<0xFFFF::little-16>>},
               %ItemCellchangeCmd{location: 0x2405, exchange: 0x200C},
               %ItemEquipAck{error: 0x281}
             ] = sent

      assert log == ""
      assert stored(p) == [{9, 5, @sword, 1}]
      assert_state_stored!(t, p, after_state)
      assert worn(map, p) == []
      assert game_log() == ["item_moved"]
    end

    test "option 13 lowers the level demand", t do
      options = attr(:weapon, option_flag: 1, options: [{13, 1}])
      {p, state} = in_world!(t, [{9, 0, @axe, 1, options}], %{class: 2, level: 39})
      {%{sent: [_, _, %ItemEquipAck{error: 0x281}]}, _log} = equip(state, 0)
      assert stored(p) == [{8, 12, @axe, 1}]

      {_p, plain} = in_world!(t, [{9, 0, @axe, 1}], %{class: 2, level: 39, name: "Equip2", slot: 1})
      assert {:error, :level} = Zone.Equip.plan_equip(plain.items, 39, 2, 0)
      assert {:ok, _plan} = Zone.Equip.plan_equip(plain.items, 40, 2, 0)
    end
  end

  describe "bind on equip" do
    test "the first equip binds: stored, in the 0x3002 and in the item state", t do
      {p, state} = in_world!(t, [{9, 0, @belonged, 1}], %{class: 4, level: 110})
      assert {:ok, %{attr: %{bound: false}}} = Zone.Items.fetch(state.items, 9, 0)
      assert {:ok, %{bind?: true}} = Zone.Equip.plan_equip(state.items, 110, 4, 0)

      {%{sent: sent, state: after_state}, _log} = equip(state, 0)
      assert [%ItemEquipchangeCmd{location: 7, item: bytes}, _cell, %ItemEquipAck{error: 0x281}] = sent
      assert {:ok, %{attr: %{bound: true} = attr}} = Zone.Items.fetch(after_state.items, 8, 7)
      assert {:ok, ^bytes} = ItemAttr.item(@belonged, attr)
      assert_state_stored!(t, p, after_state)
    end

    test "a refused equip stores nothing", t do
      {p, state} = in_world!(t, [{9, 0, @belonged, 1}], %{class: 1, level: 110})
      before = Factory.item_attr({:character, p.character_id}, 9, 0)

      {%{sent: [%ItemEquipAck{error: 0x285}]}, _log} = equip(state, 0)
      assert Factory.item_attr({:character, p.character_id}, 9, 0) == before
      assert stored(p) == [{9, 0, @belonged, 1}]
      assert {:ok, %{attr: %{bound: false}}} = Zone.Items.fetch(state.items, 9, 0)
      assert game_log() == []
    end

    test "a second equip of the bound item binds nothing more and writes only item_moved rows", t do
      {p, state} = in_world!(t, [{9, 0, @belonged, 1}], %{class: 4, level: 110})
      {%{state: worn_state}, _log} = equip(state, 0)
      {%{state: off_state}, _log} = unequip(worn_state, 7, 0)
      assert {:ok, %{bind?: false}} = Zone.Equip.plan_equip(off_state.items, 110, 4, 0)

      {%{state: again, sent: [_, _, %ItemEquipAck{error: 0x281}]}, _log} = equip(off_state, 0)
      assert {:ok, %{attr: %{bound: true}}} = Zone.Items.fetch(again.items, 8, 7)
      assert_state_stored!(t, p, again)
      assert game_log() == ["item_moved", "item_moved", "item_moved"]
    end
  end

  # {name, seeds, character attrs, request, answer hex, text}
  @refusals [
    {"a slot out of range", [], %{}, {:equip, 200}, "11308302", "no item in the slot"},
    {"an empty cell", [], %{}, {:equip, 5}, "11308302", "no item in the slot"},
    {"an item without an equipment slot", [{9, 0, @potion, 10}], %{}, {:equip, 0}, "11308302",
     "the item has no equipment slot"},
    {"a ring slot other than 15 and 16", [{9, 0, @ring, 1}], %{}, {:ring, 0, 14}, "11308302",
     "not a ring or not a ring slot"},
    {"a ring request for a sword", [{9, 0, @sword, 1}], %{}, {:ring, 0, 15}, "11308302",
     "not a ring or not a ring slot"},
    {"an item without game data", [{9, 0, @no_row, 1}], %{}, {:equip, 0}, "11308402",
     "the item or a worn piece is unknown or unreadable"},
    {"an unknown piece in a slot the item covers", [{9, 0, @axe, 1}, {8, 10, @no_row, 1}], %{class: 2, level: 40},
     {:equip, 0}, "11308402", "the item or a worn piece is unknown or unreadable"},
    {"an unknown piece in the target slot", [{9, 0, @sword, 1}, {8, 12, @no_row, 1}], %{}, {:equip, 0}, "11308402",
     "the item or a worn piece is unknown or unreadable"},
    {"a class the item forbids", [{9, 0, @sword, 1}], %{class: 6}, {:equip, 0}, "11308502",
     "the class may not wear the item"},
    {"a level below DemandLv", [{9, 0, @axe, 1}], %{class: 2, level: 39}, {:equip, 0}, "11308502",
     "the level is too low"},
    {"a ring below its DemandLv (no reduction)", [{9, 0, @ring, 1}], %{level: 4}, {:ring, 0, 15}, "11308502",
     "the level is too low"},
    {"no free inventory cell for the shield",
     [{8, 10, @shield, 1}, {8, 12, @sword, 1}, {9, 0, @axe, 1}] ++ for(slot <- 1..47, do: {9, slot, @potion, 1}),
     %{class: 2, level: 40}, {:equip, 0}, "11308e02", "no free inventory slot for a piece that must come off"},
    {"a shield with a two-handed skin weapon in 13", [{9, 0, @shield, 1}, {8, 13, @skin_claw, 1}], %{}, {:equip, 0},
     "11309302", "the weapon skin or the two-handed weapon does not fit"},
    {"a two-handed skin weapon into 13 with a shield worn", [{9, 0, @skin_claw, 1}, {8, 10, @shield, 1}], %{class: 21},
     {:equip, 0}, "11309302", "the weapon skin or the two-handed weapon does not fit"},
    {"a skin shield with a two-hander in 12", [{9, 0, @skin_shield, 1}, {8, 12, @axe, 1}], %{class: 2, level: 40},
     {:equip, 0}, "11309302", "the weapon skin or the two-handed weapon does not fit"},
    {"a two-hander into 12 with a skin shield worn", [{9, 0, @axe, 1}, {8, 29, @skin_shield, 1}],
     %{class: 2, level: 40}, {:equip, 0}, "11309302", "the weapon skin or the two-handed weapon does not fit"},
    {"a weapon next to a skin of another weapon type", [{9, 0, @sword, 1}, {8, 13, @skin_claw, 1}], %{}, {:equip, 0},
     "11309302", "the weapon skin or the two-handed weapon does not fit"},
    {"unequip: slotequip out of range", [], %{}, {:unequip, 30, 0}, "1330c202", "slot out of range"},
    {"unequip: slotinven out of range", [{8, 12, @sword, 1}], %{}, {:unequip, 12, 48}, "1330c202", "slot out of range"},
    {"unequip: an empty equipment slot", [], %{}, {:unequip, 12, 0}, "1330c402", "no item in the equipment slot"},
    {"unequip: an unreadable piece", [{8, 12, @no_row, 1}], %{}, {:unequip, 12, 0}, "1330c402",
     "no item in the equipment slot"},
    {"unequip: an occupied inventory cell", [{8, 12, @sword, 1}, {9, 0, @potion, 1}], %{}, {:unequip, 12, 0},
     "1330c402", "the inventory slot is occupied"}
  ]

  for {name, seeds, attrs, request, answer, text} <- @refusals do
    test "refusal: #{name}", t do
      {p, state} = in_world!(t, unquote(Macro.escape(seeds)), unquote(Macro.escape(attrs)))
      before = stored(p)
      verb = if match?({:unequip, _, _}, unquote(Macro.escape(request))), do: "unequip", else: "equip"

      {run, log} = send_request(state, unquote(Macro.escape(request)))
      assert Enum.map(run.sent, &hex/1) == [unquote(answer)]
      refute run.closed?
      assert log =~ "[debug] Zone: #{verb} refused: character #{p.character_id}, #{unquote(text)}, peer flow-test"
      assert run.state == state
      assert stored(p) == before
      assert game_log() == []
    end
  end

  defp send_request(state, {:equip, slot}), do: equip(state, slot)
  defp send_request(state, {:ring, slot, equip}), do: ring(state, slot, equip)
  defp send_request(state, {:unequip, equip, slot}), do: unequip(state, equip, slot)

  describe "state and failures" do
    test "step :loading: 0x282 for 0x300F and 0x3010, 0x2c2 for 0x3012", t do
      {p, state} = in_world!(t, [{9, 0, @sword, 1}])
      loading = %{state | step: :loading}

      for {fun, answer, verb} <- [
            {fn -> equip(loading, 0) end, "11308202", "equip"},
            {fn -> ring(loading, 0, 15) end, "11308202", "equip"},
            {fn -> unequip(loading, 12, 0) end, "1330c202", "unequip"}
          ] do
        {run, log} = fun.()
        assert Enum.map(run.sent, &hex/1) == [answer]
        refute run.closed?
        assert log =~ "[debug] Zone: #{verb} refused: character #{p.character_id}, not in the world, peer flow-test"
      end

      assert stored(p) == [{9, 0, @sword, 1}]
    end

    test "a dangling UseClass, a dangling BT_Inx: 0x285; a missing slot row: 0x283", t do
      {p, state} = in_world!(t, [{9, 0, @sword, 1}])

      for {schema, answer} <- [
            {GameData.UseClassTypeInfo, "11308502"},
            {GameData.BelongTypeInfo, "11308502"},
            {GameData.ItemServerEquipTypeInfo, "11308302"}
          ] do
        key = {GameData, schema}
        table = :persistent_term.get(key)
        :persistent_term.put(key, %{table | rows: %{}})

        try do
          {run, _log} = equip(state, 0)
          assert Enum.map(run.sent, &hex/1) == [answer]
          refute run.closed?
        after
          :persistent_term.put(key, table)
        end
      end

      assert stored(p) == [{9, 0, @sword, 1}]
    end

    test "a stored row that differs from the item state closes the connection and sends nothing", t do
      {p, state} = in_world!(t, [{9, 0, @sword, 1}])
      cid = p.character_id

      {1, _} =
        Persistence.Repo.active().update_all(from(i in Persistence.ItemInstance, where: i.character_id == ^cid),
          set: [slot: 5]
        )

      {run, log} = equip(state, 0)
      assert run.closed?
      assert run.sent == []

      assert log =~
               "[error] Zone: connection closed: equipment change failed: character #{cid}, the stored items differ from the item state, peer flow-test"

      assert stored(p) == [{9, 5, @sword, 1}]
      assert game_log() == []
    end

    test "result/2 of a database failure and of a player off the map", t do
      {_p, state} = in_world!(t, [])

      assert {^state, [{:close, :error, "equipment change failed: character 7, database failure"}]} =
               Zone.Equip.result(state, {:failed, 7, :database})

      assert {^state, [{:log, :debug, "equip dropped: not on the map"}]} = Zone.Equip.result(state, :not_on_map)
    end

    test "a player that left the map: the request is dropped with one debug line", t do
      {p, state} = in_world!(t, [{9, 0, @sword, 1}])
      assert {:ok, _player} = Zone.Presence.leave(p)

      {run, log} = equip(state, 0)
      refute run.closed?
      assert run.sent == []
      assert log =~ "[debug] Zone: equip dropped: not on the map, peer flow-test"
      assert stored(p) == [{9, 0, @sword, 1}]
    end

    test "a map instance lost after the write closes; the change is stored", t do
      {p, state} = in_world!(t, [{8, 12, @sword, 1}])
      dead = %{p | map: dead_pid()}

      {run, log} = unequip(%{state | presence: dead}, 12, 0)
      assert run.closed?
      assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance lost, peer flow-test/, log)
      assert stored(p) == [{9, 0, @sword, 1}]
      assert game_log() == ["item_moved"]
    end

    test "a dead map instance closes with one line; nothing is written", t do
      {p, state} = in_world!(t, [{9, 0, @sword, 1}])
      dead = %{p | map: dead_pid()}

      {run, log} = equip(%{state | presence: dead}, 0)
      assert run.closed?
      assert run.sent == []
      assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance lost, peer flow-test/, log)
      assert stored(p) == [{9, 0, @sword, 1}]
      assert game_log() == []
    end
  end
end
