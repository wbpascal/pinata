defmodule Persistence.EquipmentTest do
  use ExUnit.Case, async: true

  alias Persistence.Equipment

  test "item_id/2 and upgrade/2 per slot" do
    equipment =
      Equipment.new([
        %{slot: 12, item_id: 1250, upgrade: 3},
        %{slot: 10, item_id: 751, upgrade: 18},
        %{slot: 7, item_id: 0, upgrade: 255}
      ])

    for {slot, item_id, upgrade} <- [
          # worn
          {12, 1250, 3},
          # empty
          {1, 0xFFFF, 0},
          # an upgrade above 15: its low four bits
          {10, 751, 2},
          {7, 0, 15}
        ] do
      assert Equipment.item_id(equipment, slot) == item_id, "item_id of slot #{slot}"
      assert Equipment.upgrade(equipment, slot) == upgrade, "upgrade of slot #{slot}"
    end
  end

  test "the empty equipment" do
    assert Equipment.item_id(Equipment.new([]), 12) == 0xFFFF
    assert Equipment.upgrade(Equipment.new([]), 12) == 0
    assert Equipment.worn(Equipment.new([])) == []
  end

  test "worn/1 is in slot order whatever the input order" do
    equipment =
      Equipment.new([
        %{slot: 25, item_id: 30_817, upgrade: 0},
        %{slot: 3, item_id: 4, upgrade: 0},
        %{slot: 12, item_id: 5, upgrade: 2}
      ])

    assert Equipment.worn(equipment) == [
             %{slot: 3, item_id: 4, upgrade: 0},
             %{slot: 12, item_id: 5, upgrade: 2},
             %{slot: 25, item_id: 30_817, upgrade: 0}
           ]
  end

  test "look_slots/0: the 20 slots of the equipment look" do
    assert Equipment.look_slots() == [1, 24, 12, 7, 10, 19, 21, 22, 20, 8, 27, 28, 26, 11, 13, 9, 17, 18, 25, 29]
  end
end
