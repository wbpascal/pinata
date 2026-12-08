defmodule Persistence.GameLogTest do
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.ItemInstance
  alias Persistence.Shortcut
  alias Persistence.Skill

  @fields ~w(logged_at type account_id character_id actor_account_id map item_key item_id count cen_delta cen_after other_character_id details)a
  @null Map.new(@fields, &{&1, nil})
  @logged_at DateTime.from_unix!(1_794_733_600)
  @saved %{map: "Eld", x: 1234, y: 5678, hp: 77, sp: 33}

  setup do
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    {:ok, id} = Persistence.create_account("admin", "pw")
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_794_733_600_925_868)

    on_exit(fn ->
      Application.delete_env(:pinata, :clock_source)
      Application.put_env(:pinata, :game_log_enabled, true)
    end)

    %{id: id}
  end

  defp repo, do: Persistence.Repo.active()

  defp rows, do: repo().all(from(g in Persistence.GameLog, order_by: g.id))

  defp row(expected), do: Map.merge(@null, Map.put(expected, :logged_at, @logged_at))

  defp take(rows), do: Enum.map(rows, &Map.take(&1, @fields))

  defp count(schema), do: repo().aggregate(schema, :count)

  defp attrs(id, overrides \\ %{}) do
    Map.merge(
      %{
        world_id: 0,
        account_id: id,
        slot: 2,
        name: "New",
        level: 1,
        exp: 0,
        login_map: "RouN",
        login_x: 6888,
        login_y: 7045,
        hp: 100,
        sp: 50,
        hp_stones: 3,
        sp_stones: 4,
        money: 0,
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

  defp log_off, do: Application.put_env(:pinata, :game_log_enabled, false)

  # A stored inventory item of a new character: the owner and the instance of the item operations.
  defp stored_item(id, slot \\ 4) do
    c = Factory.character(id, %{slot: slot, name: "Drop#{slot}"})

    item =
      repo().insert!(%ItemInstance{
        world_id: 0,
        account_id: id,
        character_id: c.id,
        box: 9,
        slot: 4,
        item_id: 250,
        lot: 2
      })

    owner = %{world_id: 0, account_id: id, character_id: c.id}

    instance = %{key: item.id, box: 9, slot: 4, item_id: 250, lot: 2, upgrade: 0, expires_at: nil, attributes: %{}}
    {c, owner, instance}
  end

  defp item_row(type, id, c, key),
    do:
      row(%{
        type: type,
        account_id: id,
        character_id: c.id,
        map: "RouN",
        item_key: key,
        item_id: 250,
        count: 2,
        details: %{"box" => 9, "slot" => 4}
      })

  defp table_off do
    repo().query!("ALTER TABLE game_log RENAME TO game_log_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE game_log_off RENAME TO game_log") end)
  end

  defp assert_failed(log, operation) do
    assert [_] = Regex.scan(~r/\[error\] Persistence: the database failed in #{operation}:/, log)
    refute repo().in_transaction?()
  end

  describe "writes its row" do
    test "create_character/1 writes character_created and item_created per item; a refused create writes none",
         %{id: id} do
      assert {:ok, c} = Persistence.create_character(attrs(id))
      key = fn item_id -> repo().one!(from(i in ItemInstance, where: i.item_id == ^item_id, select: i.id)) end

      assert take(rows()) == [
               row(%{type: "character_created", account_id: id, character_id: c.id, details: %{"slot" => 2}}),
               row(%{
                 type: "item_created",
                 account_id: id,
                 character_id: c.id,
                 item_key: key.(46_003),
                 item_id: 46_003,
                 count: 7,
                 details: %{"box" => 9, "slot" => 0}
               }),
               row(%{
                 type: "item_created",
                 account_id: id,
                 character_id: c.id,
                 item_key: key.(62_923),
                 item_id: 62_923,
                 count: 1,
                 details: %{"box" => 8, "slot" => 12}
               })
             ]

      assert key.(46_003) < key.(62_923)
      assert {:error, :slot_in_use} = Persistence.create_character(attrs(id, %{name: "Other"}))
      assert {:error, :name_taken} = Persistence.create_character(attrs(id, %{slot: 3}))
      assert length(rows()) == 3
    end

    test "skip_tutorial/4 writes item_created per stored item; :not_found and an occupied cell write none", %{id: id} do
      weapon = %{box: 8, slot: 12, item_id: 1750, lot: 1}
      c = Factory.character(id, %{slot: 4, name: "Tut", tutorial_state: 0})
      assert {:error, :not_found} = Persistence.skip_tutorial(0, id, 5, [weapon])
      assert rows() == []

      assert {:ok, []} = Persistence.skip_tutorial(0, id, 4, [weapon])
      key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id, select: i.id))

      assert take(rows()) == [
               row(%{
                 type: "item_created",
                 account_id: id,
                 character_id: c.id,
                 item_key: key,
                 item_id: 1750,
                 count: 1,
                 details: %{"box" => 8, "slot" => 12}
               })
             ]

      d = Factory.character(id, %{slot: 5, name: "Busy", tutorial_state: 0})
      Factory.item(d.id, 12, 1250)
      assert {:ok, [^weapon]} = Persistence.skip_tutorial(0, id, 5, [weapon])
      assert length(rows()) == 1
    end

    test "delete_character/3 writes character_deleted; :not_found writes none", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Gone"})
      # an item instance gets no row of its own: the delete keeps it
      Factory.item(c.id, 12, 5)
      assert {:error, :not_found} = Persistence.delete_character(0, id, 1)
      assert rows() == []

      assert :ok = Persistence.delete_character(0, id, 4)

      assert take(rows()) == [
               row(%{type: "character_deleted", account_id: id, character_id: c.id, details: %{"slot" => 4}})
             ]
    end

    test "restore_character/1 writes none", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Back"})
      assert :ok = Persistence.delete_character(0, id, 4)
      before = rows()

      assert {:ok, _} = Persistence.restore_character(c.id)
      assert rows() == before
    end

    test "load_character/3 writes world_entered; :not_found writes none", %{id: id} do
      c = Factory.character(id, %{login_map: "Eld"})
      assert {:error, :not_found} = Persistence.load_character(0, id, c.id + 100)
      assert rows() == []

      assert {:ok, _} = Persistence.load_character(0, id, c.id)
      assert take(rows()) == [row(%{type: "world_entered", account_id: id, character_id: c.id, map: "Eld"})]
    end

    test "save_character/4 with {:leave, minutes} writes world_left", %{id: id} do
      c = Factory.character(id)
      assert :ok = Persistence.save_character(0, c.id, @saved, {:leave, 3})

      assert take(rows()) == [
               row(%{
                 type: "world_left",
                 account_id: id,
                 character_id: c.id,
                 map: "Eld",
                 details: %{"play_minutes" => 3}
               })
             ]
    end

    test "save_character/4 with :auto and {:map_change, minutes} writes none", %{id: id} do
      c = Factory.character(id)
      assert :ok = Persistence.save_character(0, c.id, @saved, :auto)
      assert :ok = Persistence.save_character(0, c.id, @saved, {:map_change, 3})
      assert rows() == []

      stored = repo().get!(Persistence.Character, c.id)
      assert {stored.login_map, stored.play_minutes, stored.logout_at} == {"Eld", 3, @logged_at}
    end

    test "drop_item/3 writes item_dropped; a mismatch writes none", %{id: id} do
      {c, owner, instance} = stored_item(id)
      assert {:error, :mismatch} = Persistence.drop_item(owner, %{instance | lot: 1}, "RouN")
      assert rows() == []
      assert :ok = Persistence.drop_item(owner, instance, "RouN")
      assert take(rows()) == [item_row("item_dropped", id, c, instance.key)]
    end

    test "return_dropped_item/3 writes item_drop_returned; a mismatch writes none", %{id: id} do
      {c, owner, instance} = stored_item(id)
      assert {:error, :mismatch} = Persistence.return_dropped_item(owner, instance, "RouN")
      assert rows() == []
      :ok = Persistence.drop_item(owner, instance, "RouN")
      assert :ok = Persistence.return_dropped_item(owner, instance, "RouN")

      assert take(rows()) == [
               item_row("item_dropped", id, c, instance.key),
               item_row("item_drop_returned", id, c, instance.key)
             ]
    end

    test "destroy_item/3 writes item_destroyed; a mismatch writes none", %{id: id} do
      {c, owner, instance} = stored_item(id)
      assert {:error, :mismatch} = Persistence.destroy_item(owner, %{instance | slot: 5}, "RouN")
      assert rows() == []
      assert :ok = Persistence.destroy_item(owner, instance, "RouN")
      assert take(rows()) == [item_row("item_destroyed", id, c, instance.key)]
    end
  end

  describe "switched off" do
    test "every operation succeeds and writes no row", %{id: id} do
      log_off()
      assert {:ok, c} = Persistence.create_character(attrs(id))
      assert {:ok, _} = Persistence.load_character(0, id, c.id)
      assert :ok = Persistence.save_character(0, c.id, @saved, {:leave, 3})
      assert :ok = Persistence.delete_character(0, id, 2)
      Factory.character(id, %{slot: 4, name: "Tut", tutorial_state: 0})
      assert {:ok, []} = Persistence.skip_tutorial(0, id, 4, [%{box: 8, slot: 12, item_id: 1750, lot: 1}])
      {_c, owner, instance} = stored_item(id, 5)
      assert :ok = Persistence.drop_item(owner, instance, "RouN")
      assert :ok = Persistence.return_dropped_item(owner, instance, "RouN")
      assert :ok = Persistence.destroy_item(owner, instance, "RouN")
      assert rows() == []
    end
  end

  describe "a failing log insert rolls the action back" do
    test "create_character/1", %{id: id} do
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.create_character(attrs(id)) end)
      assert_failed(log, "create_character")
      assert Persistence.list_characters(0, id) == {:ok, []}
      assert {count(ItemInstance), count(Skill), count(Shortcut)} == {0, 0, 0}
    end

    test "skip_tutorial/4", %{id: id} do
      Factory.character(id, %{slot: 4, name: "Tut", tutorial_state: 0})
      table_off()
      item = %{box: 8, slot: 12, item_id: 1750, lot: 1}
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.skip_tutorial(0, id, 4, [item]) end)
      assert_failed(log, "skip_tutorial")
      assert {:ok, [%{tutorial_state: 0}]} = Persistence.list_characters(0, id)
      assert count(ItemInstance) == 0
    end

    test "delete_character/3", %{id: id} do
      Factory.character(id, %{slot: 4, name: "Kept"})
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.delete_character(0, id, 4) end)
      assert_failed(log, "delete_character")
      assert {:ok, [%{name: "Kept"}]} = Persistence.list_characters(0, id)
    end

    test "load_character/3", %{id: id} do
      c = Factory.character(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.load_character(0, id, c.id) end)
      assert_failed(log, "load_character")
    end

    test "save_character/4 with {:leave, minutes}", %{id: id} do
      c = Factory.character(id, %{login_map: "RouN"})
      table_off()

      log =
        TestLog.capture(fn -> assert {:error, :database} = Persistence.save_character(0, c.id, @saved, {:leave, 3}) end)

      assert_failed(log, "save_character")
      stored = repo().get!(Persistence.Character, c.id)
      assert {stored.login_map, stored.play_minutes, stored.logout_at} == {"RouN", 0, nil}
    end

    test "drop_item/3", %{id: id} do
      {_c, owner, instance} = stored_item(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.drop_item(owner, instance, "RouN") end)
      assert_failed(log, "drop_item")
      assert count(ItemInstance) == 1
    end

    test "return_dropped_item/3", %{id: id} do
      {_c, owner, instance} = stored_item(id)
      :ok = Persistence.drop_item(owner, instance, "RouN")
      table_off()

      log =
        TestLog.capture(fn -> assert {:error, :database} = Persistence.return_dropped_item(owner, instance, "RouN") end)

      assert_failed(log, "return_dropped_item")
      assert count(ItemInstance) == 0
    end

    test "destroy_item/3", %{id: id} do
      {_c, owner, instance} = stored_item(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.destroy_item(owner, instance, "RouN") end)
      assert_failed(log, "destroy_item")
      assert count(ItemInstance) == 1
    end
  end

  test "the statements of operation.md, \"Game log\", run", %{id: id} do
    c = Factory.character(id)
    assert {:ok, _} = Persistence.load_character(0, id, c.id)

    [_before, section] = "docs/user/operation.md" |> File.read!() |> String.split("\n## Game log\n", parts: 2)
    section = section |> String.split(~r/^## /m, parts: 2) |> hd()
    blocks = Regex.scan(~r/```sql\n(.*?)```/s, section, capture: :all_but_first)
    assert length(blocks) >= 4

    for [sql] <- blocks do
      repo().query!(sql |> String.trim() |> String.trim_trailing(";"))
    end
  end
end
