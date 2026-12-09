defmodule Zone.MapEntryTest do
  use ExUnit.Case, async: true

  defp player(fields \\ %{}) do
    character = %{
      id: 2,
      slot: 0,
      name: "Test1235",
      level: 120,
      exp: 10,
      login_map: "RouN",
      login_x: 6477,
      login_y: 9844,
      hp: 3043,
      sp: 2851,
      race: 2,
      class: 11,
      gender: 1,
      hair: 4,
      hair_color: 0,
      face: 0,
      admin_level: 0
    }

    struct!(
      %Zone.Player{
        character: character,
        max_hp: character.hp,
        max_sp: character.sp,
        world_no: 0,
        map: "RouN",
        x: 6477,
        y: 9844,
        walk_speed: 33,
        run_speed: 127,
        map_type: 0,
        equipment: Persistence.Equipment.new([]),
        max_hp: character.hp,
        max_sp: character.sp,
        address: "172.16.42.231",
        last_good: {6477, 9844},
        handle: 8000
      },
      fields
    )
  end

  defp items(fields \\ %{}) do
    struct!(
      %Zone.Items{
        owner: %{world_id: 0, account_id: 1, character_id: 2},
        cen: 99_999_634_524,
        hp_stones: 386,
        sp_stones: 364,
        cells: %{}
      },
      fields
    )
  end

  defp instance(box, slot, item_id) do
    {:ok, {%{class: class}, _server}} = GameData.item(item_id)

    %Zone.Items.Instance{
      key: 1,
      box: box,
      slot: slot,
      item_id: item_id,
      lot: 1,
      upgrade: 0,
      expires_at: nil,
      attr: Proto.Packets.ItemAttr.default(class)
    }
  end

  defp opcodes(packets), do: Enum.map(packets, & &1.__struct__.opcode())
  defp hex(packet), do: packet |> Proto.encode() |> Base.encode16(case: :lower)

  test "login/2: the first burst in wire order" do
    packets = Zone.MapEntry.login(player(), items())

    assert opcodes(packets) ==
             [0x1038, 0x1039, 0x103A, 0x103B, 0x10CE, 0x10D7, 0x103D, 0x103E] ++
               [0x1047, 0x1049, 0x104A, 0x1048, 0x10DE, 0x441E, 0x1802]

    # the captured 0x1038 of 26_11_15_idle_in_world with fame, stat distribution and admin level 0
    assert hex(hd(packets)) ==
             "3810" <>
               "02000000546573743132333500000000000000000000000000780a000000000000000000000082016c01e30b0000230b" <>
               "000000000000000000005c54714817000000526f754e00000000000000004d190000742600005a0000000000000000" <>
               "00000000000000000000"

    assert hex(Enum.at(packets, 1)) == "3910ae040000"
    assert hex(Enum.at(packets, 2)) == "3a10020000000100"
    assert hex(Enum.at(packets, 3)) == "3b100200000000000c0000000000"
    # an empty box 9 and 8 send nothing, box 15 is sent empty
    assert hex(Enum.at(packets, 8)) == "4710000f01"
    assert hex(Enum.at(packets, 11)) == "4810ffffffff"
    assert hex(Enum.at(packets, 12)) == "de10000000000000000040420f0000000000"

    ack = List.last(packets)
    assert %Proto.Packets.MapLoginAck{handle: 8000, x: 6477, y: 9844} = ack
    assert %{max_hp: 3043, max_sp: 2851, prev_exp: 0, max_lp: 0} = ack.param
    assert byte_size(Proto.encode(ack)) == 2 + 242
  end

  test "login/2: the soul stone counters of 0x1038 come from the items, the maxima of 0x1802 from the level row" do
    cleric = player(%{character: %{player().character | class: 6, level: 33}})
    packets = Zone.MapEntry.login(cleric, items(%{hp_stones: 15, sp_stones: 51}))
    assert %Proto.Packets.CharClientBaseCmd{hp_stones: 15, sp_stones: 51} = hd(packets)
    assert %{max_hp_stone: 100, max_sp_stone: 114, max_hp: 3043, max_sp: 2851} = List.last(packets).param

    no_row = player(%{character: %{player().character | class: 0}})
    assert %{max_hp_stone: 0, max_sp_stone: 0} = List.last(Zone.MapEntry.login(no_row, items())).param
  end

  test "login/2: the item boxes in the order 9, 8, 15" do
    cells = %{{9, 4} => instance(9, 4, 3203), {8, 10} => instance(8, 10, 1250)}
    packets = Zone.MapEntry.login(player(), items(%{cells: cells}))
    boxes = for %Proto.Packets.CharClientItemCmd{box: box, count: count} <- packets, do: {box, count}
    assert boxes == [{9, 1}, {8, 1}, {15, 0}]
    assert Enum.slice(opcodes(packets), 8, 4) == [0x1047, 0x1047, 0x1047, 0x1049]
  end

  test "login_complete/2: the second burst in wire order" do
    p = player(%{equipment: Persistence.Equipment.new([%{slot: 8, item_id: 35_740, upgrade: 0}])})
    packets = Zone.MapEntry.login_complete(p, [])

    assert opcodes(packets) ==
             [0x10E4, 0x10E7, 0x10EA] ++
               List.duplicate(0x1C04, 29) ++
               [0x1C02, 0x583A, 0x105B, 0x203E, 0x9010, 0x182B, 0x1123, 0x482C, 0x10D4, 0x1827] ++
               [0x1035, 0x240E, 0x240F, 0x245F]

    assert Enum.map(Enum.slice(packets, 3, 2), &hex/1) == ["041c401f01", "041c401f02"]
    # the captured 0x1C02
    assert hex(Enum.at(packets, 32)) == "021c401f9c8b08"
    assert hex(Enum.at(packets, 35)) == "3e2021007f00"

    assert hex(Enum.at(packets, 38)) ==
             "2311" <> "0000" <> String.duplicate("ff", 48)

    refresh = Enum.at(packets, 42)
    assert length(refresh.params) == 26
    assert hd(refresh.params) == %Proto.Packets.ParamChange{flag: 0x10, value: 3043}
    assert Enum.at(refresh.params, 1) == %Proto.Packets.ParamChange{flag: 0x11, value: 2851}
    assert Enum.all?(Enum.drop(refresh.params, 2), &(&1.value == 0))
    # the captured 0x240E, 0x240F and 0x245F
    assert Enum.map(Enum.take(packets, -3), &hex/1) == ["0e24e30b00000100", "0f24230b0000", "5f2400000000"]
  end

  test "login_complete/2: the sight packets go out directly after 0x583A" do
    sight = [%Proto.Packets.BriefinfoCharacterCmd{chars: []}, %Proto.Packets.BriefinfoMobCmd{mobs: []}]
    ops = player(%{}) |> Zone.MapEntry.login_complete(sight) |> opcodes()
    at = Enum.find_index(ops, &(&1 == 0x583A))
    assert Enum.slice(ops, at, 4) == [0x583A, 0x1C07, 0x1C09, 0x105B]
  end

  test "an admin level sends 0x2011 and 0x10C6 at their positions" do
    packets = Zone.MapEntry.login_complete(player(%{admin_level: 100}), [])
    ops = opcodes(packets)

    assert Enum.slice(ops, -12, 12) ==
             [0x9010, 0x182B, 0x2011, 0x1123, 0x10C6, 0x482C, 0x10D4, 0x1827] ++
               [0x1035, 0x240E, 0x240F, 0x245F]

    # "From 172.16.42.231" as captured, with the unwritten first byte (Z09-B54) as 0
    assert hex(Enum.find(packets, &match?(%Proto.Packets.ActNoticeCmd{}, &1))) ==
             "1120" <> "00" <> "12" <> Base.encode16("From 172.16.42.231", case: :lower)

    assert hex(Enum.find(packets, &match?(%Proto.Packets.CharAdminLevelInformCmd{}, &1))) == "c61064"
    assert Enum.at(Zone.MapEntry.login(player(%{admin_level: 100}), items()), 0).admin_level == 100
  end

  test "placeholder answers of the login-time requests" do
    assert hex(Zone.MapEntry.Placeholders.reward_inventory()) == "2d300000"
    assert hex(Zone.MapEntry.Placeholders.charged_inventory()) == "2130411003" <> "0000"
  end
end
