defmodule GameDataTest do
  use ExUnit.Case, async: true

  @dir System.fetch_env!("PINATA_TEST_DATA_DIR")

  test "the tables of the WorldManager part load without warnings" do
    assert {:ok, tables, []} = GameData.Loader.parse(@dir, WorldManager.game_data(), true)
    assert map_size(tables) == 17
  end

  test "bad names" do
    assert [%{bad_name: "GM"} | _] =
             Enum.filter(GameData.lookup(GameData.BadNameFilter, :type, 1), &(&1.bad_name == "GM"))
  end

  test "character defaults" do
    assert {:ok, one} = GameData.fetch(GameData.CharDefault, 1)
    assert %{start_map: "RouN", start_x: 6888, start_y: 7045, hp: 52, sp: 10, init_level: 1} = one

    assert {:ok, %{start_map: "Eld", start_x: 12_259, start_y: 13_434, init_level: 60, init_exp: 24_346_145}} =
             GameData.fetch(GameData.CharDefault, 26)

    assert GameData.fetch(GameData.CharDefault, 2) == :error
  end

  test "tutorial default items" do
    for {class, item_id} <- [{1, 250}, {6, 750}, {11, 1250}, {16, 1750}, {21, 57_363}] do
      assert [%{item_id: ^item_id, lot: 1}] = GameData.lookup(GameData.TutorialDefaultItem, :class, class)
    end

    assert GameData.lookup(GameData.TutorialDefaultItem, :class, 99) == []
  end

  test "lookup by class" do
    assert [%{item_id: 46_003, lot: 1} = item] = GameData.lookup(GameData.CharDefaultItem, :class, 1)
    assert [first | _] = items = GameData.lookup(GameData.CharDefaultItem, :class, 26)
    assert length(items) == 12
    assert first.item_id == 62_923
    assert List.last(items).item_id == 46_012
    assert GameData.lookup(GameData.CharDefaultItem, :class, 99) == []

    assert {:ok, %GameData.ItemInfo{id: 46_003}} = GameData.follow(item, :item_id)
  end

  test "follow a reference" do
    {:ok, one} = GameData.fetch(GameData.CharDefault, 1)
    assert {:ok, %GameData.MapInfo{map_name: "RouN"}} = GameData.follow(one, :start_map)
  end

  test "client data tables" do
    assert {:ok, %{value: 60}} = GameData.fetch(GameData.SingleData, "ChrLevel_CanCreateSen")
    assert {:ok, %{grade: 0}} = GameData.fetch(GameData.HairInfo, 0)
    assert {:ok, %{grade: 255}} = GameData.fetch(GameData.FaceInfo, 1)
  end

  test "a missing data directory is reported with the import task" do
    assert {:error, [message]} = GameData.load("/nonexistent/pinata", [], strict_references: true)
    assert message =~ "mix pinata.import_data"
  end

  describe "digest/1" do
    @describetag :tmp_dir

    defp make(dir, files) do
      Enum.each(files, fn {name, content} ->
        File.mkdir_p!(Path.dirname(Path.join(dir, name)))
        File.write!(Path.join(dir, name), content)
      end)

      dir
    end

    # Excluded where this OS user cannot create symlinks (test_helper.exs).
    @tag :symlink
    test "does not enter symlinked directories", %{tmp_dir: tmp} do
      files = [{"a.txt", "one"}, {"sub/b.txt", "two"}]
      base = GameData.digest(make(Path.join(tmp, "a"), files))
      loop = make(Path.join(tmp, "loop"), files)
      File.ln_s!(loop, Path.join(loop, "self"))
      File.ln_s!(loop, Path.join(loop, "sub/up"))
      assert GameData.digest(loop) == base
    end

    test "depends on content, names and the file set", %{tmp_dir: tmp} do
      files = [{"a.txt", "one"}, {"sub/b.txt", "two"}]
      base = GameData.digest(make(Path.join(tmp, "a"), files))
      assert base =~ ~r/^[0-9a-f]{64}$/
      assert GameData.digest(make(Path.join(tmp, "same"), files)) == base
      refute GameData.digest(make(Path.join(tmp, "byte"), [{"a.txt", "onf"}, {"sub/b.txt", "two"}])) == base
      refute GameData.digest(make(Path.join(tmp, "name"), [{"c.txt", "one"}, {"sub/b.txt", "two"}])) == base
      refute GameData.digest(make(Path.join(tmp, "extra"), [{"x", ""} | files])) == base
    end

    test "leaves out the top-level SQLite files", %{tmp_dir: tmp} do
      files = [{"a.txt", "one"}]
      base = GameData.digest(make(Path.join(tmp, "a"), files))
      assert GameData.digest(make(Path.join(tmp, "b"), [{"pinata.db", "x"}, {"pinata.db-wal", "y"} | files])) == base
    end
  end

  test "the tables of the Zone part load without warnings" do
    assert {:ok, tables, []} = GameData.Loader.parse(@dir, Zone.game_data(), true)
    assert map_size(tables) == 22
    assert {:ok, %{sight: 1600}} = GameData.fetch(GameData.MapInfo, "RouN")

    counts = %{
      GameData.FieldList => 153,
      GameData.ShineNpc => 537,
      GameData.LinkTable => 236,
      GameData.NpcItemList => 1985,
      GameData.ChrCommon => 15,
      GameData.ClassParam => 4050,
      GameData.MobInfo => 2842,
      GameData.TownPortal => 8,
      GameData.SpamerPenalty => 10,
      GameData.SpamerPenaltyRule => 1,
      GameData.ActionViewInfo => 105,
      GameData.ItemInfo => 14_989,
      GameData.ItemInfoServer => 14_989,
      GameData.ItemServerEquipTypeInfo => 34,
      GameData.ItemSort => 59,
      GameData.BelongTypeInfo => 11,
      GameData.ItemMoney => 540,
      GameData.KQItem => 2,
      GameData.UseClassTypeInfo => 39,
      GameData.ItemUseEffect => 240,
      GameData.ActiveSkill => 2791
    }

    for {schema, count} <- counts, do: assert(map_size(tables[schema].rows) == count)
    assert {:ok, %GameData.KQItem{pickup_limit: 1}} = GameData.fetch(GameData.KQItem, "KQ_Ice01")
  end

  test "the equipment slot table and the columns that name it" do
    assert length(GameData.all(GameData.ItemServerEquipTypeInfo)) == 34
    assert length(GameData.ItemServerEquipTypeInfo.slots()) == 25

    assert {:ok, row} = GameData.fetch(GameData.ItemServerEquipTypeInfo, 22)
    assert GameData.ItemServerEquipTypeInfo.mark(row, 12) == 1
    assert GameData.ItemServerEquipTypeInfo.mark(row, 10) == 2

    assert {:ok, ring} = GameData.fetch(GameData.ItemServerEquipTypeInfo, 18)
    assert GameData.ItemServerEquipTypeInfo.mark(ring, 15) == 1
    assert GameData.ItemServerEquipTypeInfo.mark(ring, 16) == 1

    assert {:ok, none} = GameData.fetch(GameData.ItemServerEquipTypeInfo, 0)
    assert Enum.all?(GameData.ItemServerEquipTypeInfo.slots(), &(GameData.ItemServerEquipTypeInfo.mark(none, &1) != 1))
    assert GameData.ItemServerEquipTypeInfo.mark(row, 0) == 0
    assert GameData.ItemServerEquipTypeInfo.mark(row, 30) == 0

    assert {:ok, {%{weapon_type: 1}, %{iset_index: 21}}} = GameData.item(250)
    assert {:ok, {%{two_hand: 1, weapon_type: 4}, %{iset_index: 22}}} = GameData.item(352)
    assert {:ok, {_info, %{iset_index: 19}}} = GameData.item(200)
  end

  test "item use tables" do
    rows = GameData.all(GameData.ItemUseEffect)
    assert length(rows) == 240
    assert Enum.count(rows, &GameData.ItemUseEffect.potion?/1) == 51

    assert {:ok, row} = GameData.fetch(GameData.ItemUseEffect, "BestLowHpPotion")

    assert %GameData.ItemUseEffect{
             use_effect_a: :hp_up,
             use_value_a: 250,
             use_effect_b: :none,
             use_effect_c: :none
           } = row

    assert {:ok, %GameData.ItemInfo{id: 3500, item_use_skill: "UsePotion"}} = GameData.follow(row, :item_index)

    assert %GameData.ActiveSkill{cast_time: 0, dly_time: 3000} =
             List.last(GameData.lookup(GameData.ActiveSkill, :inx_name, "UsePotion"))

    assert [%{can_item: 0} | _] = GameData.lookup(GameData.FieldList, :map_id_client, "EldPri")
    assert [%{can_item: 1} | _] = GameData.lookup(GameData.FieldList, :map_id_client, "RouN")
  end

  test "the ItemSortOrder of an item is the row position of its ItemSort_Index" do
    for {id, order} <- [{3500, 3}, {250, 28}, {352, 30}, {200, 40}, {0, 44}, {400, 28}, {401, 28}] do
      assert {:ok, {_info, server}} = GameData.item(id)
      assert GameData.item_sort_order(server) == {:ok, order}
    end

    assert {:ok, {%{grade_type: 1}, _server}} = GameData.item(401)
    assert {:ok, {%{grade_type: 0}, _server}} = GameData.item(400)

    assert GameData.item_sort_order(%GameData.ItemInfoServer{
             id: 0,
             vanish: 0,
             looting: 0,
             kq_item: 0,
             iset_index: 0,
             item_sort: "NO_SUCH_GROUP"
           }) == :error
  end

  test "item tables" do
    assert {:ok, {info, server}} = GameData.item(0)

    assert %GameData.ItemInfo{
             inx_name: "LeatherBoots",
             type: :equ,
             class: :boot,
             max_lot: 1,
             equip: :shoes,
             two_hand: 0,
             grade_type: 0,
             demand_lv: 2,
             use_class: 2,
             buy_price: 13,
             sell_price: 2,
             buy_demand_lv: 1,
             bt_inx: 0,
             item_func: :none
           } = info

    assert %GameData.ItemInfoServer{id: 0, vanish: 60_000, looting: 20_000, kq_item: 0, item_sort: "IS_SHOES"} = server
    assert GameData.item(65_535) == :error
    assert GameData.ItemInfo.equip_slot(:shoes) == 21
    assert GameData.ItemInfo.equip_slot(:righthand) == 12
    assert {:ok, {%{class: :weapon}, _server}} = GameData.item(1250)
    assert {:ok, {%{item_func: :justrevival}, _server}} = GameData.item(30_168)

    assert {:ok, %GameData.BelongTypeInfo{bt_inx: 0, no_drop: 0}} = GameData.follow(info, :bt_inx)

    assert {:ok, %{put_on_belonged: 0, no_drop: 1, no_sell: 1, no_storage: 1, no_trade: 1, no_delete: 1}} =
             GameData.fetch(GameData.BelongTypeInfo, 7)

    assert {:ok, %{put_on_belonged: 1}} = GameData.fetch(GameData.BelongTypeInfo, 8)

    assert {:ok, %GameData.UseClassTypeInfo{use_class: 2} = use} = GameData.follow(info, :use_class)
    assert GameData.UseClassTypeInfo.allows?(use, 1)
    assert GameData.UseClassTypeInfo.allows?(use, 5)
    refute GameData.UseClassTypeInfo.allows?(use, 6)
    refute GameData.UseClassTypeInfo.allows?(use, 0)
    refute GameData.UseClassTypeInfo.allows?(use, 28)

    assert {:ok, %{fig: 1, sav: 1, ass: 1}} = GameData.fetch(GameData.UseClassTypeInfo, 1)
    assert {:ok, %{fig: 0, sav: 0}} = GameData.fetch(GameData.UseClassTypeInfo, 0)

    assert GameData.lookup(GameData.ItemInfo, :inx_name, "Q_Pickaxe") |> Enum.map(& &1.id) == [3178, 3228]
  end

  test "class level table: soul stone columns" do
    assert {:ok,
            %GameData.ClassParam{
              soul_hp: 443,
              max_soul_hp: 100,
              price_hp_stone: 55,
              soul_sp: 590,
              max_soul_sp: 114,
              price_sp_stone: 37
            }} = GameData.ClassParam.fetch(6, 33)

    assert {:ok,
            %GameData.ClassParam{
              file: "ParamFighterServer",
              soul_hp: 784,
              max_soul_hp: 170,
              price_hp_stone: 80,
              soul_sp: 439,
              max_soul_sp: 84,
              price_sp_stone: 42
            }} = GameData.ClassParam.fetch(1, 40)

    assert {:ok,
            %GameData.ClassParam{
              soul_hp: 36,
              max_soul_hp: 15,
              price_hp_stone: 3,
              soul_sp: 8,
              max_soul_sp: 7,
              price_sp_stone: 1
            }} = GameData.ClassParam.fetch(1, 1)

    assert GameData.ClassParam.fetch(0, 1) == :error
    assert GameData.ClassParam.fetch(28, 1) == :error
    assert GameData.ClassParam.fetch(1, 151) == :error
  end

  test "map flags for items and soul stones" do
    assert [%{can_item: 0, can_stone: 1}] = GameData.lookup(GameData.FieldList, :map_id_client, "EldPri")
    assert [%{can_item: 1, can_stone: 1}] = GameData.lookup(GameData.FieldList, :map_id_client, "RouN")
  end

  test "plain field maps" do
    maps = GameData.plain_field_maps()
    names = Enum.map(maps, & &1.map_id_client)
    assert length(maps) == 88
    assert GameData.count(GameData.FieldList) == 153
    assert Enum.uniq(names) == names
    for name <- ["Linkfield01", "Linkfield02", "Wedding", "RouN"], do: assert(name in names)
    refute "GuildT01" in names
    assert %{map_id_client: "Rou", map_name: "Roumen", chat: 1, shout: 1} = hd(maps)
  end

  test "map table samples" do
    assert [
             %{
               mob_name: "RouSmithJames",
               x: 5645,
               y: 8824,
               direct: -62,
               npc_menu: 1,
               role: "Merchant",
               role_arg: "Weapon"
             }
             | _
           ] =
             GameData.lookup(GameData.ShineNpc, :map, "RouN")

    assert [%{map_server: "RouCos02", map_client: "RouCos02", x: 17_418, y: 13_832, direct: 80, party: 1}] =
             GameData.lookup(GameData.LinkTable, :argument, "GateRou1")

    assert {:ok, %{argument: 5}} = GameData.fetch(GameData.ChrCommon, "ShoutLevel")
    assert {:ok, %{argument: 2}} = GameData.fetch(GameData.ChrCommon, "ShoutDelay")
    assert [%{id: 0}] = GameData.lookup(GameData.MobInfo, :inx_name, "Slime")
    assert {:ok, %{min_level: 1, group: 0, map_name: "RouN", x: 5874, y: 6530}} = GameData.fetch(GameData.TownPortal, 0)
    assert {:ok, %{chat_block_time: 10, probate_time: 15}} = GameData.fetch(GameData.SpamerPenalty, 1)
    assert {:ok, %{second_rule: 3000, repeat_rule: 3}} = GameData.fetch(GameData.SpamerPenaltyRule, 1)
    assert {:ok, %{action_type: 1}} = GameData.fetch(GameData.ActionViewInfo, 7)
    assert {:ok, %{action_type: 0}} = GameData.fetch(GameData.ActionViewInfo, 0)
    assert {:ok, %{action_type: 2}} = GameData.fetch(GameData.ActionViewInfo, 31)
    assert :error = GameData.fetch(GameData.ActionViewInfo, 21)
  end
end
