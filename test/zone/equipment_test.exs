defmodule Zone.EquipmentTest do
  use ExUnit.Case, async: true

  @no_row 65_535

  defp hex(packet), do: packet |> Proto.encode() |> Base.encode16(case: :lower)

  test "one worn item per class group" do
    items = [
      {%{slot: 10, item_id: 1250, upgrade: 2}, :weapon},
      {%{slot: 11, item_id: 1500, upgrade: 1}, :shield},
      {%{slot: 12, item_id: 35_740, upgrade: 0}, :cosweapon},
      {%{slot: 13, item_id: 7000, upgrade: 0}, :amulet},
      {%{slot: 14, item_id: 9999, upgrade: 0}, :unknown}
    ]

    briefs = Enum.flat_map(items, fn {item, class} -> Zone.Equipment.brief(8000, item, class) end)

    assert Enum.map(briefs, &hex/1) == [
             # weapon: upgrade, slot (Z18-B10: written), no licence mob
             "051c401fe20402" <> "0a" <> "ffffff",
             "031c401fdc05010b",
             "021c401f9c8b0c",
             # the amulet sends nothing; an unknown class shows an empty slot
             "041c401f0e"
           ]
  end

  test "briefs/2: the classes from ItemInfo, in slot order" do
    assert GameData.fetch(GameData.ItemInfo, @no_row) == :error

    equipment =
      Persistence.Equipment.new([
        %{slot: 10, item_id: 1250, upgrade: 2},
        %{slot: 8, item_id: 35_740, upgrade: 0},
        %{slot: 14, item_id: @no_row, upgrade: 0}
      ])

    assert Enum.map(Zone.Equipment.briefs(8000, equipment), &hex/1) ==
             ["021c401f9c8b08", "051c401fe204020affffff", "041c401f0e"]
  end

  test "class/1" do
    assert Zone.Equipment.class(1250) == :weapon
    assert Zone.Equipment.class(@no_row) == :unknown
  end

  test "brief/3 has a clause for every class" do
    {"Class", {:enum, mapping}} = Keyword.fetch!(GameData.ItemInfo.__schema__().columns, :class)
    item = %{slot: 10, item_id: 1250, upgrade: 0}

    for class <- [:unknown | Map.values(mapping)] do
      assert is_list(Zone.Equipment.brief(8000, item, class))
    end
  end

  test "change_briefs/2: one brief per changed slot, in order (capture §31.6, handle 0x1F47)" do
    assert Zone.Equipment.class(2000) == :amulet

    changes = [{10, :empty}, {12, %{item_id: 352, upgrade: 0}}]

    assert Enum.map(Zone.Equipment.change_briefs(0x1F47, changes), &hex/1) ==
             ["041c471f0a", "051c471f6001000cffffff"]

    assert Enum.map(Zone.Equipment.change_briefs(0x1F47, [{10, %{item_id: 200, upgrade: 0}}]), &hex/1) ==
             ["031c471fc800000a"]

    assert Zone.Equipment.change_briefs(0x1F47, [{15, %{item_id: 2000, upgrade: 0}}]) == []
  end
end
