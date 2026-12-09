defmodule Persistence.CharactersTest do
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  @keys ~w(id slot name level login_map race class gender hair hair_color face kq_map kq_x kq_y kq_date tutorial_state tutorial_step rename_right rename_resets_relations equipment)a

  setup do
    :ok = TestSessions.empty_accounts()
    {:ok, id} = Persistence.create_account("admin", "pw")
    %{id: id}
  end

  test "lists in slot order with equipment, without other storages or other accounts", %{id: id} do
    {:ok, other} = Persistence.create_account("other", "pw")
    b = Factory.character(id, %{slot: 2, name: "B"})
    a = Factory.character(id, %{slot: 1, name: "A"})
    Factory.character(other, %{slot: 0, name: "C"})
    Factory.character(id, %{slot: 0, name: "W", world_id: 1})
    Factory.item(a.id, 12, 5, 2)
    Factory.item(a.id, 3, 4)

    Persistence.Repo.active().insert!(%Persistence.ItemInstance{
      world_id: 0,
      account_id: id,
      character_id: a.id,
      box: 1,
      slot: 5,
      item_id: 9
    })

    Factory.item(b.id, 1, 7)

    assert {:ok, [first, second]} = Persistence.list_characters(0, id)
    assert Enum.sort(Map.keys(first)) == Enum.sort(@keys)
    assert [first.name, second.name] == ["A", "B"]

    assert Persistence.Equipment.worn(first.equipment) == [
             %{slot: 3, item_id: 4, upgrade: 0},
             %{slot: 12, item_id: 5, upgrade: 2}
           ]

    assert Persistence.Equipment.worn(second.equipment) == [%{slot: 1, item_id: 7, upgrade: 0}]
    assert {:ok, []} = Persistence.list_characters(0, id + 100)
  end

  test "a database failure is an error value" do
    Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
    assert {:error, :database} = Persistence.list_characters(0, 1)
  end

  test "a name that is not UTF-8 is stored unchanged", %{id: id} do
    name = <<0xC7>> <> String.duplicate("a", 19)
    Factory.character(id, %{name: name})
    assert {:ok, [%{name: ^name}]} = Persistence.list_characters(0, id)
  end

  describe "constraints" do
    test "each bad row is refused", %{id: id} do
      Factory.character(id, %{slot: 1, name: "Taken"})

      bad = [
        %{slot: 6},
        %{name: String.duplicate("a", 21)},
        %{name: ""},
        %{level: 0},
        %{level: 256},
        %{slot: 1, name: "Free"},
        %{slot: 2, name: "TAKEN"},
        %{id: 4_294_967_296}
      ]

      for attrs <- bad do
        attrs = Map.put_new(attrs, :name, "Name#{map_size(attrs)}#{attrs[:level]}")
        assert catch_error(Factory.character(id, attrs)), inspect(attrs)
      end

      # the same name in another world is allowed
      Factory.character(id, %{slot: 2, name: "TAKEN", world_id: 1})
    end

    test "an item with item_id 65536 is refused", %{id: id} do
      c = Factory.character(id)
      assert catch_error(Factory.item(c.id, 1, 65_536))
    end

    test "an item instance outside its box, slot or owner rule is refused", %{id: id} do
      c = Factory.character(id)
      row = %{world_id: 0, account_id: id, character_id: c.id, box: 9, slot: 0, item_id: 1}

      bad = [
        %{row | character_id: nil},
        %{row | box: 6},
        %{row | box: 64},
        %{row | slot: 1024}
      ]

      for attrs <- bad do
        assert catch_error(Persistence.Repo.active().insert!(struct!(Persistence.ItemInstance, attrs))), inspect(attrs)
      end
    end
  end

  describe "create_character/1" do
    alias Persistence.ItemInstance
    alias Persistence.Shortcut
    alias Persistence.Skill

    defp attrs(id, overrides \\ %{}) do
      Map.merge(
        %{
          world_id: 0,
          account_id: id,
          slot: 0,
          name: "New",
          level: 1,
          exp: 123_456_789_012,
          login_map: "RouN",
          login_x: 6888,
          login_y: 7045,
          hp: 100,
          sp: 50,
          hp_stones: 3,
          sp_stones: 4,
          money: 5_000_000_000,
          race: 1,
          class: 1,
          gender: 0,
          hair: 1,
          hair_color: 2,
          face: 3,
          tutorial_state: 0,
          items: [%{box: 9, slot: 0, item_id: 46_003, lot: 7}, %{box: 8, slot: 12, item_id: 62_923, lot: 1}],
          skills: [29_200, 29_201],
          shortcuts: [%{slot: 1, code: 2, value: 3}]
        },
        overrides
      )
    end

    defp count(schema), do: Persistence.Repo.active().aggregate(schema, :count)

    test "stores the character with its items, skills and shortcuts", %{id: id} do
      Application.put_env(:pinata, :clock_source, TestClock)
      TestClock.set(1_794_733_600_925_868)
      on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)

      assert {:ok, c} = Persistence.create_character(attrs(id))
      assert {:ok, [^c]} = Persistence.list_characters(0, id)
      assert Persistence.Equipment.worn(c.equipment) == [%{slot: 12, item_id: 62_923, upgrade: 0}]
      assert c.kq_date == ~U[2026-11-15 09:06:40Z]
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == {2, 2, 1}

      repo = Persistence.Repo.active()

      assert repo.one(from(c in Persistence.Character, select: {c.exp, c.login_x, c.money})) ==
               {123_456_789_012, 6888, 5_000_000_000}

      assert repo.one(from(i in ItemInstance, where: i.box == 9, select: i.lot)) == 7
    end

    test "slot in use wins over name taken, a name is unique per world", %{id: id} do
      {:ok, other} = Persistence.create_account("other", "pw")
      assert {:ok, _} = Persistence.create_character(attrs(id))
      assert {:error, :slot_in_use} = Persistence.create_character(attrs(id, %{name: "Else"}))
      assert {:error, :slot_in_use} = Persistence.create_character(attrs(id))
      assert {:error, :name_taken} = Persistence.create_character(attrs(id, %{slot: 1, name: "NEW"}))
      assert {:error, :name_taken} = Persistence.create_character(attrs(other, %{name: "nEw"}))
      assert {:ok, _} = Persistence.create_character(attrs(id, %{slot: 1, world_id: 1}))
    end

    test "after :name_taken the repo is not in a transaction and nothing was written (D02-B2)", %{id: id} do
      assert {:ok, _} = Persistence.create_character(attrs(id))
      before = {count(ItemInstance), count(Skill), count(Shortcut)}
      assert {:error, :name_taken} = Persistence.create_character(attrs(id, %{slot: 1}))
      refute Persistence.Repo.active().in_transaction?()
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == before
      assert {:ok, _} = Persistence.create_character(attrs(id, %{slot: 1, name: "Free"}))
    end

    test "a database failure is an error value", %{id: id} do
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.create_character(attrs(id))
    end

    test "two starting items in one cell are a database error with its line", %{id: id} do
      items = [%{box: 9, slot: 0, item_id: 1, lot: 1}, %{box: 9, slot: 0, item_id: 2, lot: 1}]

      log =
        TestLog.capture(fn ->
          assert {:error, :database} = Persistence.create_character(attrs(id, %{items: items}))
        end)

      assert [_] =
               Regex.scan(
                 ~r/\[error\] Persistence: the database failed in create_character: a starting item cell is occupied/,
                 log
               )

      assert {:ok, []} = Persistence.list_characters(0, id)
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == {0, 0, 0}
    end

    test "a name that is not UTF-8 is created and listed unchanged", %{id: id} do
      name = <<0xC7>> <> String.duplicate("a", 19)
      assert {:ok, _} = Persistence.create_character(attrs(id, %{name: name}))
      assert {:ok, [%{name: ^name}]} = Persistence.list_characters(0, id)
    end
  end

  describe "delete_character/3" do
    alias Persistence.ItemInstance
    alias Persistence.Shortcut
    alias Persistence.Skill

    test "marks the character as deleted and keeps what it owns", %{id: id} do
      Application.put_env(:pinata, :clock_source, TestClock)
      TestClock.set(1_794_733_600_925_868)
      on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)

      {:ok, first} = Persistence.create_character(attrs(id))
      {:ok, _} = Persistence.create_character(attrs(id, %{slot: 1, name: "Keep"}))
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == {4, 4, 2}

      assert :ok = Persistence.delete_character(0, id, 0)
      assert {:ok, [%{name: "Keep"}]} = Persistence.list_characters(0, id)
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == {4, 4, 2}
      assert Persistence.Repo.active().get!(Persistence.Character, first.id).deleted_at == ~U[2026-11-15 09:06:40Z]
      refute Persistence.Repo.active().in_transaction?()
    end

    test "an empty slot, a slot out of range, another account and another world are not found", %{id: id} do
      {:ok, other} = Persistence.create_account("other", "pw")
      {:ok, _} = Persistence.create_character(attrs(id))

      for {world, account, slot} <- [{0, id, 1}, {0, id, 6}, {0, id, 255}, {0, other, 0}, {1, id, 0}] do
        assert {:error, :not_found} = Persistence.delete_character(world, account, slot)
      end

      assert {:ok, [%{name: "New"}]} = Persistence.list_characters(0, id)
      assert :ok = Persistence.delete_character(0, id, 0)
      assert {:error, :not_found} = Persistence.delete_character(0, id, 0)
    end

    test "the slot and the name are free at once", %{id: id} do
      {:ok, first} = Persistence.create_character(attrs(id))
      assert :ok = Persistence.delete_character(0, id, 0)
      assert {:ok, second} = Persistence.create_character(attrs(id))
      assert second.id > first.id
    end

    test "a database failure is an error value", %{id: id} do
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.delete_character(0, id, 0)
    end

    test "a deleted character is invisible to every operation", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Gone", tutorial_state: 0})
      assert :ok = Persistence.delete_character(0, id, 0)

      saved = %{map: "Eld", x: 1, y: 2, hp: 3, sp: 4}
      assert {:error, :not_found} = Persistence.load_character(0, id, c.id)
      assert {:error, :not_found} = Persistence.load_items(0, id, c.id)
      assert {:error, :not_found} = Persistence.save_character(0, c.id, saved, :auto)
      assert {:error, :not_found} = Persistence.rename_character(0, id, 0, "Other")
      assert {:error, :not_found} = Persistence.skip_tutorial(0, id, 0, [])
      assert {:error, :unknown} = Persistence.set_admin_level(0, "Gone", 1)

      assert {:error, {:no_character, "Gone"}} =
               Persistence.place_characters(0, [%{name: "Gone", map: "Eld", x: 1, y: 1}])

      assert {:ok, []} = Persistence.list_characters(0, id)

      row = Persistence.Repo.active().get!(Persistence.Character, c.id)
      assert {row.name, row.admin_level, row.login_map, row.tutorial_state} == {"Gone", 0, c.login_map, 0}
    end

    test "set_admin_level/3 and place_characters/2 reach the live character of a name, not the deleted one", %{
      id: id
    } do
      gone = Factory.character(id, %{slot: 0, name: "Twin"})
      assert :ok = Persistence.delete_character(0, id, 0)
      live = Factory.character(id, %{slot: 1, name: "Twin"})

      assert :ok = Persistence.set_admin_level(0, "twin", 7)
      assert :ok = Persistence.place_characters(0, [%{name: "TWIN", map: "Eld", x: 11, y: 12}])

      row = fn c -> Persistence.Repo.active().get!(Persistence.Character, c.id) end
      assert {row.(live).admin_level, row.(live).login_map, row.(live).login_x} == {7, "Eld", 11}
      assert {row.(gone).admin_level, row.(gone).login_map, row.(gone).login_x} == {0, gone.login_map, gone.login_x}
    end
  end

  describe "restore_character/1" do
    alias Persistence.ItemInstance
    alias Persistence.Shortcut
    alias Persistence.Skill

    defp deleted_at(id), do: Persistence.Repo.active().get!(Persistence.Character, id).deleted_at

    test "restores the character with its items", %{id: id} do
      {:ok, c} = Persistence.create_character(attrs(id))
      assert :ok = Persistence.delete_character(0, id, 0)

      assert {:ok, %{world_id: 0, account_id: ^id, slot: 0}} = Persistence.restore_character(c.id)
      assert {:ok, [^c]} = Persistence.list_characters(0, id)
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == {2, 2, 1}
      assert {:ok, _} = Persistence.load_character(0, id, c.id)
      assert deleted_at(c.id) == nil
      refute Persistence.Repo.active().in_transaction?()
    end

    test "refused when the slot is taken", %{id: id} do
      {:ok, first} = Persistence.create_character(attrs(id))
      assert :ok = Persistence.delete_character(0, id, 0)
      {:ok, second} = Persistence.create_character(attrs(id))

      assert {:error, :slot_in_use} = Persistence.restore_character(first.id)
      assert {:ok, [listed]} = Persistence.list_characters(0, id)
      assert listed.id == second.id
      assert %DateTime{} = deleted_at(first.id)
    end

    test "refused when the name is taken", %{id: id} do
      {:ok, first} = Persistence.create_character(attrs(id))
      assert :ok = Persistence.delete_character(0, id, 0)
      {:ok, second} = Persistence.create_character(attrs(id, %{slot: 1}))
      assert {:error, :name_taken} = Persistence.restore_character(first.id)

      assert :ok = Persistence.rename_character(0, id, 1, "nEW")
      assert {:error, :name_taken} = Persistence.restore_character(first.id)

      assert {:ok, [%{id: listed}]} = Persistence.list_characters(0, id)
      assert listed == second.id
      assert %DateTime{} = deleted_at(first.id)
    end

    test "an unknown id and a live character", %{id: id} do
      {:ok, c} = Persistence.create_character(attrs(id))
      assert {:error, :not_found} = Persistence.restore_character(c.id + 100)
      assert {:error, :not_deleted} = Persistence.restore_character(c.id)
    end

    test "two deleted characters of one slot: one restores, the other is then refused", %{id: id} do
      {:ok, first} = Persistence.create_character(attrs(id))
      assert :ok = Persistence.delete_character(0, id, 0)
      {:ok, second} = Persistence.create_character(attrs(id, %{name: "Again"}))
      assert :ok = Persistence.delete_character(0, id, 0)

      assert {:ok, %{slot: 0}} = Persistence.restore_character(second.id)
      assert {:error, :slot_in_use} = Persistence.restore_character(first.id)
      assert {:ok, [%{name: "Again"}]} = Persistence.list_characters(0, id)
    end

    test "a database failure is an error value" do
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.restore_character(1)
    end

    test "the purge statement of the user documentation", %{id: id} do
      Application.put_env(:pinata, :clock_source, TestClock)
      on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)
      repo = Persistence.Repo.active()

      {:ok, old} = Persistence.create_character(attrs(id))
      {:ok, new} = Persistence.create_character(attrs(id, %{slot: 1, name: "Newer"}))
      {:ok, live} = Persistence.create_character(attrs(id, %{slot: 2, name: "Live"}))
      deleted_rows = fn -> repo.query!("SELECT count(*) FROM game_log WHERE type = 'character_deleted'").rows end
      [[before]] = deleted_rows.()

      TestClock.set(1_794_733_600_000_000)
      assert :ok = Persistence.delete_character(0, id, 0)
      TestClock.set(1_794_733_602_000_000)
      assert :ok = Persistence.delete_character(0, id, 1)

      repo.query!("DELETE FROM characters WHERE deleted_at < '2026-11-15T09:06:41Z'")

      ids = repo.all(from(c in Persistence.Character, select: c.id, order_by: c.id))
      assert ids == [new.id, live.id]

      owners = fn schema -> repo.all(from(r in schema, select: r.character_id, distinct: true, order_by: 1)) end
      assert owners.(ItemInstance) == [new.id, live.id]
      assert owners.(Skill) == [new.id, live.id]
      assert owners.(Shortcut) == [new.id, live.id]

      assert deleted_rows.() == [[before + 2]]
      assert old.id < new.id

      repo.query!("DELETE FROM characters WHERE id = #{new.id} AND deleted_at IS NOT NULL")
      repo.query!("DELETE FROM characters WHERE id = #{live.id} AND deleted_at IS NOT NULL")

      assert repo.all(from(c in Persistence.Character, select: c.id)) == [live.id]
      assert owners.(ItemInstance) == [live.id]
      assert owners.(Skill) == [live.id]
      assert owners.(Shortcut) == [live.id]
    end
  end

  describe "load_character/3" do
    test "the stored values, without items and cen", %{id: id} do
      c =
        Factory.character(id, %{
          slot: 1,
          name: "Load",
          level: 7,
          exp: 10,
          login_x: 6477,
          login_y: 9844,
          hp: 52,
          sp: 10,
          money: 99_999_634_524,
          hp_stones: 3,
          sp_stones: 4,
          race: 2,
          class: 11,
          gender: 1,
          hair: 4,
          hair_color: 5,
          face: 6,
          admin_level: 100
        })

      Factory.item(c.id, 25, 30_817)
      Factory.item(c.id, 10, 1250, 3)

      assert {:ok, loaded} = Persistence.load_character(0, id, c.id)

      assert loaded == %{
               id: c.id,
               slot: 1,
               name: "Load",
               level: 7,
               exp: 10,
               login_map: "RouN",
               login_x: 6477,
               login_y: 9844,
               hp: 52,
               sp: 10,
               race: 2,
               class: 11,
               gender: 1,
               hair: 4,
               hair_color: 5,
               face: 6,
               admin_level: 100
             }
    end

    test "another account's character and another world are not found", %{id: id} do
      {:ok, other} = Persistence.create_account("other", "pw")
      c = Factory.character(other, %{name: "Theirs"})
      assert {:error, :not_found} = Persistence.load_character(0, id, c.id)
      assert {:error, :not_found} = Persistence.load_character(1, other, c.id)
    end

    test "a database failure is an error value", %{id: id} do
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.load_character(0, id, 1)
    end
  end

  describe "load_items/3" do
    test "the cen and the instances of inventory and equipment in box and slot order", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Items", money: 99_999_634_524})
      other = Factory.character(id, %{slot: 1, name: "Other"})
      expires_at = ~U[2026-11-15 21:30:00Z]
      repo = Persistence.Repo.active()

      worn = Factory.item(c.id, 12, 1250, 3)
      Factory.item(c.id, 7, 5000)
      Factory.item(other.id, 7, 5000)

      seed = fn owner, box, slot, item_id, lot ->
        Factory.item_instance(%{owner: owner, box: box, slot: slot, item_id: item_id, lot: lot, attr: nil})
      end

      seed.({:character, c.id}, 9, 3, 3203, 50)
      seed.({:character, c.id}, 9, 0, 1250, 1)
      seed.({:character, c.id}, 12, 0, 31_000, 1)
      seed.({:character, other.id}, 9, 0, 3203, 2)
      seed.({:account, id}, 6, 0, 3203, 7)

      {1, _} =
        repo.update_all(
          from(i in Persistence.ItemInstance, where: i.character_id == ^c.id and i.box == 9 and i.slot == 0),
          set: [expires_at: expires_at, attributes: %{"bound" => true}]
        )

      key = fn box, slot ->
        repo.one!(
          from(i in Persistence.ItemInstance,
            where: i.character_id == ^c.id and i.box == ^box and i.slot == ^slot,
            select: i.id
          )
        )
      end

      assert {:ok, %{cen: 99_999_634_524, instances: instances}} = Persistence.load_items(0, id, c.id)

      assert instances == [
               %{
                 key: key.(8, 7),
                 box: 8,
                 slot: 7,
                 item_id: 5000,
                 lot: 1,
                 upgrade: 0,
                 expires_at: nil,
                 attributes: %{}
               },
               %{
                 key: worn.id,
                 box: 8,
                 slot: 12,
                 item_id: 1250,
                 lot: 1,
                 upgrade: 3,
                 expires_at: nil,
                 attributes: %{}
               },
               %{
                 key: key.(9, 0),
                 box: 9,
                 slot: 0,
                 item_id: 1250,
                 lot: 1,
                 upgrade: 0,
                 expires_at: expires_at,
                 attributes: %{"bound" => true}
               },
               %{
                 key: key.(9, 3),
                 box: 9,
                 slot: 3,
                 item_id: 3203,
                 lot: 50,
                 upgrade: 0,
                 expires_at: nil,
                 attributes: %{}
               }
             ]
    end

    test "a character without items has an empty list", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Empty", money: 12})
      assert {:ok, %{cen: 12, hp_stones: 0, sp_stones: 0, instances: []}} = Persistence.load_items(0, id, c.id)
    end

    test "the soul stone counters", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Stones", hp_stones: 3, sp_stones: 4})
      assert {:ok, %{hp_stones: 3, sp_stones: 4}} = Persistence.load_items(0, id, c.id)
    end

    test "another account's character and another world are not found", %{id: id} do
      {:ok, other} = Persistence.create_account("other", "pw")
      c = Factory.character(other, %{name: "Theirs"})
      assert {:error, :not_found} = Persistence.load_items(0, id, c.id)
      assert {:error, :not_found} = Persistence.load_items(1, other, c.id)
    end

    test "a database failure is an error value", %{id: id} do
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.load_items(0, id, 1)
    end
  end

  describe "skip_tutorial/4" do
    @weapon %{box: 8, slot: 12, item_id: 1750, lot: 1}

    test "sets tutorial state 0 to 2", %{id: id} do
      Factory.character(id, %{slot: 1, name: "Tut", tutorial_state: 0})
      assert {:ok, []} = Persistence.skip_tutorial(0, id, 1, [])
      assert {:ok, [%{tutorial_state: 2}]} = Persistence.list_characters(0, id)
      refute Persistence.Repo.active().in_transaction?()
    end

    test "stores the tutorial items", %{id: id} do
      c = Factory.character(id, %{slot: 1, name: "Tut", tutorial_state: 0})
      assert {:ok, []} = Persistence.skip_tutorial(0, id, 1, [@weapon])
      assert {:ok, [%{tutorial_state: 2}]} = Persistence.list_characters(0, id)
      assert Factory.item_instances({:character, c.id}) == [{8, 12, 1750, 1}]
    end

    test "an occupied cell is not given and listed", %{id: id} do
      c = Factory.character(id, %{slot: 1, name: "Tut", tutorial_state: 0})
      Factory.item(c.id, 12, 1250)
      assert {:ok, [@weapon]} = Persistence.skip_tutorial(0, id, 1, [@weapon])
      assert {:ok, [%{tutorial_state: 2}]} = Persistence.list_characters(0, id)
      assert Factory.item_instances({:character, c.id}) == [{8, 12, 1250, 1}]
    end

    test "a state other than 0 and an empty slot are not found", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Done", tutorial_state: 1})
      assert {:error, :not_found} = Persistence.skip_tutorial(0, id, 0, [@weapon])
      assert {:error, :not_found} = Persistence.skip_tutorial(0, id, 2, [@weapon])
      assert {:ok, [%{tutorial_state: 1}]} = Persistence.list_characters(0, id)
      assert Factory.item_instances({:character, c.id}) == []
    end

    test "a database failure is an error value", %{id: id} do
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.skip_tutorial(0, id, 0, [])
    end
  end

  describe "rename_character/4" do
    test "renames, and the list shows the new name", %{id: id} do
      {:ok, _} = Persistence.create_character(attrs(id))
      assert :ok = Persistence.rename_character(0, id, 0, "Newer")
      assert {:ok, [%{name: "Newer"}]} = Persistence.list_characters(0, id)
    end

    test "an empty slot and another account's slot are not found", %{id: id} do
      {:ok, other} = Persistence.create_account("other", "pw")
      {:ok, _} = Persistence.create_character(attrs(id))
      assert {:error, :not_found} = Persistence.rename_character(0, id, 1, "Free")
      assert {:error, :not_found} = Persistence.rename_character(0, other, 0, "Free")
    end

    test "a name of another character in another letter case is taken, and nothing changes", %{id: id} do
      {:ok, _} = Persistence.create_character(attrs(id))
      {:ok, _} = Persistence.create_character(attrs(id, %{slot: 1, name: "Keep"}))
      assert {:error, :name_taken} = Persistence.rename_character(0, id, 0, "KEEP")
      assert {:ok, [%{name: "New"}, %{name: "Keep"}]} = Persistence.list_characters(0, id)
      assert :ok = Persistence.rename_character(0, id, 0, "Free")
      refute Persistence.Repo.active().in_transaction?()
    end
  end

  describe "save_character/4" do
    @saved %{map: "Eld", x: 1234, y: 5678, hp: 77, sp: 33}

    test "an auto-save writes the five columns, not the play minutes and the logout time", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Save"})
      assert :ok = Persistence.save_character(0, c.id, @saved, :auto)
      row = Persistence.Repo.active().get!(Persistence.Character, c.id)
      assert {row.login_map, row.login_x, row.login_y, row.hp, row.sp} == {"Eld", 1234, 5678, 77, 33}
      assert {row.play_minutes, row.logout_at} == {0, nil}
      # the KQ date is the last save time (the original's p_Char_SaveLocation)
      assert abs(DateTime.to_unix(row.kq_date) - Clock.system_time(:second)) <= 5
      assert {row.name, row.level, row.money} == {c.name, c.level, c.money}
      refute Persistence.Repo.active().in_transaction?()
    end

    test "a leave adds the play minutes and sets the logout time", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Save"})
      assert :ok = Persistence.save_character(0, c.id, @saved, {:leave, 3})
      assert :ok = Persistence.save_character(0, c.id, %{@saved | x: 1}, {:leave, 3})
      row = Persistence.Repo.active().get!(Persistence.Character, c.id)
      assert {row.login_x, row.play_minutes} == {1, 6}
      assert %DateTime{} = row.logout_at
      assert {row.name, row.tutorial_state, row.kq_map} == {c.name, c.tutorial_state, c.kq_map}
    end

    test "an unknown id and another world are not found", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Save"})
      assert {:error, :not_found} = Persistence.save_character(0, c.id + 100, @saved, :auto)
      assert {:error, :not_found} = Persistence.save_character(1, c.id, @saved, {:leave, 1})
      assert Persistence.Repo.active().get!(Persistence.Character, c.id).play_minutes == 0
    end

    test "a database failure is an error value", %{id: id} do
      c = Factory.character(id, %{slot: 0, name: "Save"})
      Persistence.Repo.active().query!("ALTER TABLE characters RENAME TO characters_off")
      on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)
      assert {:error, :database} = Persistence.save_character(0, c.id, @saved, :auto)
    end
  end

  test "place_characters sets map and position, all or nothing, names without letter case", %{id: id} do
    a = Factory.character(id, %{slot: 0, name: "Alpha"})
    b = Factory.character(id, %{slot: 1, name: "Beta", login_x: 5, login_y: 6})
    row = fn c -> Persistence.Repo.active().get!(Persistence.Character, c.id) end

    assert :ok =
             Persistence.place_characters(0, [
               %{name: "BETA", map: "Rou", x: 10, y: 20},
               %{name: "alpha", map: "Eld", x: 30, y: 40}
             ])

    assert {row.(a).login_map, row.(a).login_x, row.(a).login_y} == {"Eld", 30, 40}
    assert {row.(b).login_map, row.(b).login_x, row.(b).login_y} == {"Rou", 10, 20}

    assert {:error, {:no_character, "Nobody"}} =
             Persistence.place_characters(0, [
               %{name: "Alpha", map: "RouN", x: 1, y: 2},
               %{name: "Nobody", map: "RouN", x: 1, y: 2}
             ])

    assert {row.(a).login_map, row.(a).login_x} == {"Eld", 30}

    assert {:error, {:no_character, "Alpha"}} =
             Persistence.place_characters(1, [%{name: "Alpha", map: "Rou", x: 1, y: 1}])
  end

  test "set_admin_level names without letter case, per world", %{id: id} do
    c = Factory.character(id, %{name: "Boss"})
    level = fn -> Persistence.Repo.active().get!(Persistence.Character, c.id).admin_level end
    assert level.() == 0

    assert :ok = Persistence.set_admin_level(0, "BOSS", 100)
    assert level.() == 100
    assert {:error, :unknown} = Persistence.set_admin_level(0, "Nobody", 1)
    assert {:error, :unknown} = Persistence.set_admin_level(1, "Boss", 1)
    assert level.() == 100
  end

  describe "the rename right" do
    @log_fields ~w(type account_id character_id actor_account_id map item_key item_id count cen_delta cen_after other_character_id details)a

    setup %{id: id} do
      repo = Persistence.Repo.active()
      repo.query!("DELETE FROM game_log")
      Application.put_env(:pinata, :game_log_enabled, true)
      c = Factory.character(id, %{slot: 1, name: "Old1"})
      %{c: c, owner: %{world_id: 0, account_id: id, character_id: c.id}}
    end

    defp seed(c, slot, item_id, lot) do
      :stored =
        Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

      Persistence.Repo.active().one!(
        from(i in Persistence.ItemInstance, where: i.character_id == ^c.id and i.box == 9 and i.slot == ^slot)
      )
    end

    defp item(row), do: %{key: row.id, slot: row.slot, item_id: row.item_id, lot: row.lot}

    defp stored(c), do: Persistence.Repo.active().get!(Persistence.Character, c.id)

    defp log_rows do
      Persistence.Repo.active().all(from(g in Persistence.GameLog, order_by: g.id))
      |> Enum.map(&Map.take(&1, @log_fields))
    end

    defp log_row(fields), do: Map.merge(Map.new(@log_fields, &{&1, nil}), fields)

    test "grant_rename_right with lot 1 deletes the instance, sets the right and writes the row", ctx do
      %{c: c, owner: owner, id: id} = ctx
      row = seed(c, 3, 30_175, 1)

      assert :ok = Persistence.grant_rename_right(owner, item(row), false)
      assert Factory.item_instances({:character, c.id}) == []
      assert %{rename_right: true, rename_resets_relations: false} = stored(c)

      assert log_rows() == [
               log_row(%{
                 type: "rename_right_granted",
                 account_id: id,
                 character_id: c.id,
                 item_key: row.id,
                 item_id: 30_175,
                 count: 1,
                 details: %{"box" => 9, "slot" => 3, "lot_after" => 0, "resets_relations" => false}
               })
             ]
    end

    test "grant_rename_right of the premium item sets rename_resets_relations", %{c: c, owner: owner} do
      row = seed(c, 0, 30_176, 1)
      assert :ok = Persistence.grant_rename_right(owner, item(row), true)
      assert %{rename_right: true, rename_resets_relations: true} = stored(c)
      assert [%{type: "rename_right_granted", details: %{"resets_relations" => true}}] = log_rows()
    end

    test "grant_rename_right with lot 3 leaves lot 2", %{c: c, owner: owner} do
      row = seed(c, 0, 30_175, 3)
      assert :ok = Persistence.grant_rename_right(owner, item(row), false)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 30_175, 2}]
      assert [%{details: %{"lot_after" => 2}}] = log_rows()
    end

    test "grant_rename_right with the right already set changes nothing", %{c: c, owner: owner} do
      row = seed(c, 0, 30_175, 1)

      Persistence.Repo.active().update_all(from(x in Persistence.Character, where: x.id == ^c.id),
        set: [rename_right: true]
      )

      assert {:error, :already_granted} = Persistence.grant_rename_right(owner, item(row), true)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 30_175, 1}]
      assert %{rename_resets_relations: false} = stored(c)
      assert log_rows() == []
    end

    test "grant_rename_right with a stored instance that differs rolls back", %{c: c, owner: owner} do
      row = seed(c, 0, 30_175, 1)

      assert {:error, :mismatch} = Persistence.grant_rename_right(owner, %{item(row) | lot: 2}, false)
      assert {:error, :mismatch} = Persistence.grant_rename_right(owner, %{item(row) | key: row.id + 100}, false)
      assert %{rename_right: false} = stored(c)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 30_175, 1}]
      assert log_rows() == []
    end

    test "grant_rename_right of an unknown or deleted character is not_found", %{c: c, owner: owner} do
      row = seed(c, 0, 30_175, 1)

      assert {:error, :not_found} =
               Persistence.grant_rename_right(%{owner | character_id: c.id + 100}, item(row), false)

      assert :ok = Persistence.delete_character(0, owner.account_id, 1)
      assert {:error, :not_found} = Persistence.grant_rename_right(owner, item(row), false)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 30_175, 1}]
    end

    defp give_right(c, resets? \\ false) do
      Persistence.Repo.active().update_all(from(x in Persistence.Character, where: x.id == ^c.id),
        set: [rename_right: true, rename_resets_relations: resets?]
      )
    end

    test "rename_character_by_right renames, clears the right and writes the row", %{c: c, id: id} do
      give_right(c, true)
      assert :ok = Persistence.rename_character_by_right(0, id, 1, "New1")

      assert %{name: "New1", name_key: "new1", rename_right: false, rename_resets_relations: false} = stored(c)

      assert log_rows() == [
               log_row(%{
                 type: "character_renamed",
                 account_id: id,
                 character_id: c.id,
                 details: %{
                   "slot" => 1,
                   "old_name" => Base.encode16("Old1", case: :lower),
                   "new_name" => Base.encode16("New1", case: :lower),
                   "resets_relations" => true
                 }
               })
             ]

      assert {:error, :no_right} = Persistence.rename_character_by_right(0, id, 1, "New2")
      assert %{name: "New1"} = stored(c)
    end

    test "rename_character_by_right refusals keep the right", %{c: c, id: id} do
      assert {:error, :no_right} = Persistence.rename_character_by_right(0, id, 1, "New1")
      give_right(c)
      assert {:error, :not_found} = Persistence.rename_character_by_right(0, id, 4, "New1")
      Factory.character(id, %{slot: 2, name: "Taken"})
      assert {:error, :name_taken} = Persistence.rename_character_by_right(0, id, 1, "Taken")
      assert {:error, :name_taken} = Persistence.rename_character_by_right(0, id, 1, "TAKEN")
      assert {:error, :name_taken} = Persistence.rename_character_by_right(0, id, 1, "Old1")
      assert %{name: "Old1", rename_right: true} = stored(c)
      assert log_rows() == []
    end

    test "rename_character_by_right accepts the own name in another case and a deleted character's name", ctx do
      %{c: c, id: id} = ctx
      Factory.character(id, %{slot: 3, name: "Gone"})
      assert :ok = Persistence.delete_character(0, id, 3)
      give_right(c)
      assert :ok = Persistence.rename_character_by_right(0, id, 1, "OLD1")
      assert %{name: "OLD1"} = stored(c)
      give_right(c)
      assert :ok = Persistence.rename_character_by_right(0, id, 1, "Gone")
      assert %{name: "Gone", rename_right: false} = stored(c)
    end

    test "list_characters returns the two columns", %{c: c, id: id} do
      assert {:ok, [%{rename_right: false, rename_resets_relations: false}]} = Persistence.list_characters(0, id)
      give_right(c, true)
      assert {:ok, [%{rename_right: true, rename_resets_relations: true}]} = Persistence.list_characters(0, id)
    end
  end
end
