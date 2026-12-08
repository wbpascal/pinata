defmodule WorldManager.StartingItemsTest do
  use ExUnit.Case, async: false

  alias WorldManager.StartingItems

  test "a weapon goes to box 8, at the slot of its hand" do
    {:ok, {%{equip: equip}, _server}} = GameData.item(1750)
    slot = GameData.ItemInfo.equip_slot(equip)

    assert {:ok, [%{box: 8, slot: ^slot, item_id: 1750, lot: 1}]} = StartingItems.place([%{item_id: 1750, lot: 1}])
  end

  test "weapon, item and a second weapon" do
    rows = [%{item_id: 1750, lot: 1}, %{item_id: 46_003, lot: 1}, %{item_id: 1750, lot: 1}]

    assert {:ok, [%{box: 8}, %{box: 9, slot: 0, item_id: 46_003}, %{box: 9, slot: 1, item_id: 1750}]} =
             StartingItems.place(rows)
  end

  test "an unknown item is unusable" do
    assert {:error, :unusable_item} = StartingItems.place([%{item_id: 65_535, lot: 1}])
  end

  test "no rows" do
    assert {:ok, []} = StartingItems.place([])
  end
end
