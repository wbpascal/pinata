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

  defp owner(id, c), do: %{world_id: 0, account_id: id, character_id: c.id}

  defp seed(c, slot, item_id, lot) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

    repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id and i.slot == ^slot, select: i.id))
  end

  defp purchase(owner, {expected, new}, item_id, lot, target),
    do: %{
      owner: owner,
      cen: %{expected: expected, new: new},
      map: "RouN",
      merchant: "RouSmithJames",
      item_id: item_id,
      lot: lot,
      target: target
    }

  defp sale(owner, {expected, new}, item_id, lot, instance),
    do: %{
      owner: owner,
      cen: %{expected: expected, new: new},
      map: "RouN",
      merchant: "RouItemMctPey",
      item_id: item_id,
      lot: lot,
      instance: instance
    }

  defp new_cell(slot), do: {:create, %{slot: slot, upgrade: 0, expires_at: nil, attributes: %{"option_flag" => 1}}}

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

    test "buy_item/1 writes item_bought, into a new cell and onto a stack", %{id: id} do
      c = Factory.character(id, %{money: 1000})
      assert {:ok, key} = Persistence.buy_item(purchase(owner(id, c), {1000, 931}, 751, 1, new_cell(3)))
      stack = seed(c, 5, 3500, 4)
      target = {:stack, %{key: stack, slot: 5, lot: 4}}
      assert {:ok, ^stack} = Persistence.buy_item(purchase(owner(id, c), {931, 925}, 3500, 6, target))

      assert take(rows()) == [
               row(%{
                 type: "item_bought",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: key,
                 item_id: 751,
                 count: 1,
                 cen_delta: -69,
                 cen_after: 931,
                 details: %{"box" => 9, "slot" => 3, "lot_after" => 1, "merchant" => "RouSmithJames"}
               }),
               row(%{
                 type: "item_bought",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: stack,
                 item_id: 3500,
                 count: 6,
                 cen_delta: -6,
                 cen_after: 925,
                 details: %{"box" => 9, "slot" => 5, "lot_after" => 10, "merchant" => "RouSmithJames"}
               })
             ]
    end

    test "sell_item/1 writes item_sold, whole and part; a mismatch writes none", %{id: id} do
      c = Factory.character(id, %{money: 1000})
      whole = seed(c, 0, 3000, 1)
      part = seed(c, 1, 3500, 8)

      assert {:error, :mismatch} =
               Persistence.sell_item(sale(owner(id, c), {999, 1002}, 3000, 1, %{key: whole, slot: 0, lot: 1}))

      assert rows() == []

      assert :ok = Persistence.sell_item(sale(owner(id, c), {1000, 1003}, 3000, 1, %{key: whole, slot: 0, lot: 1}))
      assert :ok = Persistence.sell_item(sale(owner(id, c), {1003, 1021}, 3500, 3, %{key: part, slot: 1, lot: 8}))

      assert take(rows()) == [
               row(%{
                 type: "item_sold",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: whole,
                 item_id: 3000,
                 count: 1,
                 cen_delta: 3,
                 cen_after: 1003,
                 details: %{"box" => 9, "slot" => 0, "lot_left" => 0, "merchant" => "RouItemMctPey"}
               }),
               row(%{
                 type: "item_sold",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: part,
                 item_id: 3500,
                 count: 3,
                 cen_delta: 18,
                 cen_after: 1021,
                 details: %{"box" => 9, "slot" => 1, "lot_left" => 5, "merchant" => "RouItemMctPey"}
               })
             ]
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
      c = Factory.character(id, %{slot: 5, name: "Shop", money: 1000})
      assert {:ok, key} = Persistence.buy_item(purchase(owner(id, c), {1000, 931}, 751, 1, new_cell(0)))
      assert :ok = Persistence.sell_item(sale(owner(id, c), {931, 946}, 751, 1, %{key: key, slot: 0, lot: 1}))
      assert Factory.cen(c.id) == 946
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

    test "buy_item/1", %{id: id} do
      c = Factory.character(id, %{money: 1000})
      stack = seed(c, 5, 3500, 4)
      table_off()

      log =
        TestLog.capture(fn ->
          assert {:error, :database} = Persistence.buy_item(purchase(owner(id, c), {1000, 931}, 751, 1, new_cell(0)))
          target = {:stack, %{key: stack, slot: 5, lot: 4}}
          assert {:error, :database} = Persistence.buy_item(purchase(owner(id, c), {1000, 994}, 3500, 6, target))
        end)

      assert [_, _] = Regex.scan(~r/\[error\] Persistence: the database failed in buy_item:/, log)
      refute repo().in_transaction?()
      assert Factory.cen(c.id) == 1000
      assert Factory.item_instances({:character, c.id}) == [{9, 5, 3500, 4}]
    end

    test "sell_item/1", %{id: id} do
      c = Factory.character(id, %{money: 1000})
      key = seed(c, 1, 3500, 8)
      table_off()

      log =
        TestLog.capture(fn ->
          assert {:error, :database} =
                   Persistence.sell_item(sale(owner(id, c), {1000, 1006}, 3500, 1, %{key: key, slot: 1, lot: 8}))
        end)

      assert_failed(log, "sell_item")
      assert Factory.cen(c.id) == 1000
      assert Factory.item_instances({:character, c.id}) == [{9, 1, 3500, 8}]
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
