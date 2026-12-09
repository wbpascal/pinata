defmodule WorldManager.AvatarTest do
  use ExUnit.Case, async: false

  setup do
    Application.put_env(:pinata, :clock_source, TestClock)
    on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)
  end

  test "the Kingdom Quest date of a character is packed in local time" do
    character = %{
      id: 2,
      slot: 0,
      name: "Test1235",
      level: 120,
      login_map: "RouN",
      race: 2,
      class: 11,
      gender: 1,
      hair: 4,
      hair_color: 0,
      face: 0,
      kq_map: "RouN",
      kq_x: 6477,
      kq_y: 9844,
      kq_date: ~U[2026-11-13 11:57:15Z],
      tutorial_state: 2,
      tutorial_step: 0,
      rename_right: false,
      rename_resets_relations: false,
      equipment: Persistence.Equipment.new([])
    }

    avatar = WorldManager.Avatar.from_character(character)
    assert avatar.kq_date == <<0xBA, 0x8D, 0xE5>>
    assert avatar.kq_date_sec == 15
    assert avatar.equip == List.duplicate(0xFFFF, 20)
    assert Proto.Packets.Avatar.__packet__().size == 130
  end

  describe "the rename right in CharIDChangeData" do
    defp change_id(right, resets) do
      character = %{
        id: 2,
        slot: 0,
        name: "Test2",
        level: 1,
        login_map: "RouN",
        race: 0,
        class: 1,
        gender: 0,
        hair: 0,
        hair_color: 0,
        face: 0,
        kq_map: "",
        kq_x: 0,
        kq_y: 0,
        kq_date: ~U[2026-11-13 11:57:15Z],
        tutorial_state: 2,
        tutorial_step: 0,
        rename_right: right,
        rename_resets_relations: resets,
        equipment: Persistence.Equipment.new([])
      }

      a = WorldManager.Avatar.from_character(character)
      {a.need_change_id, a.change_id_init, a.change_id_row_no}
    end

    test "without the right" do
      assert change_id(false, false) == {0, 0x64, 0}
    end

    test "with the right of the basic item" do
      assert change_id(true, false) == {1, 0, 1}
    end

    test "with the right of the premium item" do
      assert change_id(true, true) == {1, 1, 1}
    end
  end

  describe "unknown_items/1" do
    defp with_worn(worn), do: %{equipment: Persistence.Equipment.new(worn)}

    test "known items and an unknown item outside the look slots are not listed" do
      assert GameData.item(65_535) == :error
      worn = [%{slot: 12, item_id: 1750, upgrade: 0}, %{slot: 15, item_id: 65_535, upgrade: 0}]
      assert WorldManager.Avatar.unknown_items(with_worn(worn)) == []
    end

    test "an unknown item in a look slot is listed" do
      worn = [%{slot: 12, item_id: 65_535, upgrade: 2}, %{slot: 10, item_id: 1250, upgrade: 0}]
      assert WorldManager.Avatar.unknown_items(with_worn(worn)) == [%{slot: 12, item_id: 65_535, upgrade: 2}]
    end
  end
end
