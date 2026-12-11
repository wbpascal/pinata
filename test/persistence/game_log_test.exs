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

  defp rename_item(c, lot) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: 3, item_id: 30_175, lot: lot, attr: nil})

    key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id, select: i.id))
    %{key: key, slot: 3, item_id: 30_175, lot: lot}
  end

  defp owner(c), do: %{world_id: 0, account_id: c.account_id, character_id: c.id}

  defp owner(id, c), do: %{world_id: 0, account_id: id, character_id: c.id}

  defp potion(slot), do: %{slot: slot, item_id: 3500, lot: 10, upgrade: 0, expires_at: nil, attributes: %{}}

  defp seed(c, slot, item_id, lot) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

    repo().one!(
      from(i in ItemInstance, where: i.character_id == ^c.id and i.box == 9 and i.slot == ^slot, select: i.id)
    )
  end

  # A stored row of any box with its end time; the instance of an item operation as the connection holds it.
  defp stored(c, box, slot, expires_at) do
    row =
      repo().insert!(%ItemInstance{
        world_id: 0,
        account_id: c.account_id,
        character_id: if(box == 6, do: nil, else: c.id),
        box: box,
        slot: slot,
        item_id: 3500,
        lot: 10,
        upgrade: 0,
        expires_at: expires_at,
        attributes: %{}
      })

    %{
      key: row.id,
      box: box,
      slot: slot,
      item_id: 3500,
      lot: 10,
      upgrade: 0,
      expires_at: expires_at,
      attributes: %{}
    }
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

  defp back(owner, {expected, new}, item_id, lot, sold_key, target),
    do: %{
      owner: owner,
      cen: %{expected: expected, new: new},
      map: "RouN",
      merchant: "RouItemMctPey",
      item_id: item_id,
      lot: lot,
      sold_key: sold_key,
      target: target
    }

  defp new_cell(slot), do: {:create, %{slot: slot, upgrade: 0, expires_at: nil, attributes: %{"option_flag" => 1}}}

  defp table_off do
    repo().query!("ALTER TABLE game_log RENAME TO game_log_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE game_log_off RENAME TO game_log") end)
  end

  # a potion of the character in inventory slot 3, its key and the use_item/1 argument
  defp potion(c, lot) do
    :stored = Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: 3, item_id: 3500, lot: lot, attr: nil})
    key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id and i.slot == 3, select: i.id))

    {key,
     %{
       world_id: 0,
       account_id: c.account_id,
       character_id: c.id,
       key: key,
       slot: 3,
       item_id: 3500,
       lot: lot,
       map: "RouN"
     }}
  end

  # a character with the stacks {slot, item_id, lot} in box 9; its owner and the held instances by slot
  defp stacks(id, seeds) do
    c = Factory.character(id, %{slot: 5, name: "Stacks"})

    for {slot, item_id, lot} <- seeds do
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    {:ok, %{instances: held}} = Persistence.load_items(c.world_id, id, c.id)
    owner = %{world_id: c.world_id, account_id: id, character_id: c.id}
    {c, owner, Map.new(held, &{&1.slot, Map.take(&1, [:key, :box, :slot, :lot])})}
  end

  @stacks [{0, 3500, 10}, {1, 3500, 6}, {2, 3500, 4}]
  @stored Enum.map(@stacks, fn {slot, item_id, lot} -> {9, slot, item_id, lot} end)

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

    test "use_item/1 writes item_used with the lot after the use; a mismatch writes none", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Potion"})
      {key, used} = potion(c, 13)
      assert {:error, :mismatch} = Persistence.use_item(%{used | lot: 12})
      assert rows() == []

      assert :ok = Persistence.use_item(used)

      expected = %{
        type: "item_used",
        account_id: id,
        character_id: c.id,
        map: "RouN",
        item_key: key,
        item_id: 3500,
        count: 1
      }

      assert take(rows()) == [row(Map.put(expected, :details, %{"lot_after" => 12}))]

      d = Factory.character(id, %{slot: 5, name: "Last"})
      {last, used} = potion(d, 1)
      assert :ok = Persistence.use_item(used)

      assert [_, row] = take(rows())

      assert row ==
               row(%{expected | character_id: d.id, item_key: last} |> Map.put(:details, %{"lot_after" => 0}))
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

    test "pick_up_item/4 writes item_picked_up into a cell; a mismatch writes none", %{id: id} do
      {c, owner, instance} = stored_item(id)
      :ok = Persistence.drop_item(owner, instance, "RouN")
      repo().query!("DELETE FROM game_log")
      picked = %{instance | slot: 7}
      assert :ok = Persistence.pick_up_item(owner, picked, :cell, "RouN")
      assert {:error, :mismatch} = Persistence.pick_up_item(owner, picked, :cell, "RouN")

      assert %{id: key, box: 9, slot: 7, item_id: 250, lot: 2} = repo().get!(ItemInstance, instance.key)
      assert key == instance.key

      assert take(rows()) == [
               row(%{
                 type: "item_picked_up",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: instance.key,
                 item_id: 250,
                 count: 2,
                 details: %{"box" => 9, "slot" => 7}
               })
             ]
    end

    test "pick_up_item/4 onto a stack writes one row naming both keys", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Stack"})
      stack = seed(c, 0, 3500, 10)
      owner = owner(id, c)
      picked_key = stack + 1000
      picked = %{key: picked_key, box: 9, slot: 0, item_id: 3500, lot: 3, upgrade: 0, expires_at: nil, attributes: %{}}

      assert {:error, :mismatch} =
               Persistence.pick_up_item(owner, picked, {:stack, %{key: stack, box: 9, slot: 0, lot: 9}}, "RouN")

      assert rows() == []
      assert :ok = Persistence.pick_up_item(owner, picked, {:stack, %{key: stack, box: 9, slot: 0, lot: 10}}, "RouN")

      assert %{lot: 13} = repo().get!(ItemInstance, stack)
      assert repo().get(ItemInstance, picked_key) == nil

      assert take(rows()) == [
               row(%{
                 type: "item_picked_up",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: picked_key,
                 item_id: 3500,
                 count: 3,
                 details: %{"into_key" => stack, "box" => 9, "slot" => 0, "lot_after" => 13}
               })
             ]
    end

    test "destroy_item/3 writes item_destroyed; a mismatch writes none", %{id: id} do
      {c, owner, instance} = stored_item(id)
      assert {:error, :mismatch} = Persistence.destroy_item(owner, %{instance | slot: 5}, "RouN")
      assert rows() == []
      assert :ok = Persistence.destroy_item(owner, instance, "RouN")
      assert take(rows()) == [item_row("item_destroyed", id, c, instance.key)]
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

    test "buy_back_item/1 writes item_bought_back, into a cell and onto a stack; a mismatch writes none", %{id: id} do
      c = Factory.character(id, %{money: 100})
      cell = {:create, %{key: 777, slot: 3, upgrade: 0, expires_at: nil, attributes: %{"option_flag" => 1}}}

      assert {:error, :mismatch} = Persistence.buy_back_item(back(owner(id, c), {99, 90}, 751, 1, 777, cell))
      assert rows() == []

      assert {:ok, 777} = Persistence.buy_back_item(back(owner(id, c), {100, 85}, 751, 1, 777, cell))
      stack = seed(c, 5, 3500, 4)
      target = {:stack, %{key: stack, slot: 5, lot: 4}}
      assert {:ok, ^stack} = Persistence.buy_back_item(back(owner(id, c), {85, 79}, 3500, 6, 9000, target))

      assert take(rows()) == [
               row(%{
                 type: "item_bought_back",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: 777,
                 item_id: 751,
                 count: 1,
                 cen_delta: -15,
                 cen_after: 85,
                 details: %{
                   "box" => 9,
                   "slot" => 3,
                   "lot_after" => 1,
                   "merchant" => "RouItemMctPey",
                   "sold_key" => 777
                 }
               }),
               row(%{
                 type: "item_bought_back",
                 account_id: id,
                 character_id: c.id,
                 map: "RouN",
                 item_key: stack,
                 item_id: 3500,
                 count: 6,
                 cen_delta: -6,
                 cen_after: 79,
                 details: %{
                   "box" => 9,
                   "slot" => 5,
                   "lot_after" => 10,
                   "merchant" => "RouItemMctPey",
                   "sold_key" => 9000
                 }
               })
             ]
    end

    test "gm_create_item/2 writes gm_item_created with the GM's account as actor", %{id: id} do
      c = Factory.character(id)
      assert {:ok, made} = Persistence.gm_create_item(owner(id, c), potion(3))
      key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id, select: i.id))

      assert made == %{
               key: key,
               box: 9,
               slot: 3,
               item_id: 3500,
               lot: 10,
               upgrade: 0,
               expires_at: nil,
               attributes: %{}
             }

      assert take(rows()) == [
               row(%{
                 type: "gm_item_created",
                 account_id: id,
                 character_id: c.id,
                 actor_account_id: id,
                 item_key: key,
                 item_id: 3500,
                 count: 10,
                 details: %{"box" => 9, "slot" => 3}
               })
             ]

      # an occupied cell: a mismatch, no row
      assert {:error, :mismatch} = Persistence.gm_create_item(owner(id, c), potion(3))
      assert length(rows()) == 1
    end

    test "gm_add_cen/3 writes gm_cen_added; a stale balance writes none", %{id: id} do
      c = Factory.character(id, %{money: 500})
      assert {:ok, 600} = Persistence.gm_add_cen(owner(id, c), 500, 100)

      assert take(rows()) == [
               row(%{
                 type: "gm_cen_added",
                 account_id: id,
                 character_id: c.id,
                 actor_account_id: id,
                 cen_delta: 100,
                 cen_after: 600
               })
             ]

      assert Factory.cen(c.id) == 600
      assert {:error, :mismatch} = Persistence.gm_add_cen(owner(id, c), 500, 100)
      assert Factory.cen(c.id) == 600
      assert length(rows()) == 1
    end

    test "remove_items/3 writes item_expired per instance in key order, also for the account storage", %{id: id} do
      c = Factory.character(id)
      at = ~U[2020-01-01 00:00:00Z]
      a = stored(c, 9, 4, at)
      b = stored(c, 9, 1, at)
      d = stored(c, 6, 3, at)
      assert :ok = Persistence.remove_items(owner(id, c), :expired, [d, b, a])
      assert count(ItemInstance) == 0

      expected = fn i ->
        row(%{
          type: "item_expired",
          account_id: id,
          character_id: c.id,
          item_key: i.key,
          item_id: 3500,
          count: 10,
          details: %{"box" => i.box, "slot" => i.slot, "expires_at" => "2020-01-01T00:00:00Z"}
        })
      end

      assert take(rows()) == [expected.(a), expected.(b), expected.(d)]
    end

    test "remove_items/3 writes kq_item_removed per instance", %{id: id} do
      c = Factory.character(id)
      a = stored(c, 9, 0, nil)
      b = stored(c, 8, 12, nil)
      assert :ok = Persistence.remove_items(owner(id, c), :kq, [b, a])
      assert count(ItemInstance) == 0

      expected = fn i ->
        row(%{
          type: "kq_item_removed",
          account_id: id,
          character_id: c.id,
          item_key: i.key,
          item_id: 3500,
          count: 10,
          details: %{"box" => i.box, "slot" => i.slot}
        })
      end

      assert take(rows()) == [expected.(a), expected.(b)]
    end

    test "remove_items/3 with a stale lot deletes nothing and writes no row", %{id: id} do
      c = Factory.character(id)
      a = stored(c, 9, 0, nil)
      b = stored(c, 9, 1, nil)
      assert {:error, :mismatch} = Persistence.remove_items(owner(id, c), :kq, [a, %{b | lot: 9}])
      assert count(ItemInstance) == 2
      assert rows() == []
    end

    test "gm_clear_inventory/2 writes gm_item_destroyed per item in key order; a stale lot deletes nothing",
         %{id: id} do
      c = Factory.character(id)
      k1 = seed(c, 4, 3500, 7)
      k2 = seed(c, 1, 3500, 9)
      items = [%{key: k2, slot: 1, item_id: 3500, lot: 9}, %{key: k1, slot: 4, item_id: 3500, lot: 7}]

      assert {:error, :mismatch} =
               Persistence.gm_clear_inventory(owner(id, c), [%{key: k1, slot: 4, item_id: 3500, lot: 8} | tl(items)])

      assert rows() == []
      assert count(ItemInstance) == 2

      assert :ok = Persistence.gm_clear_inventory(owner(id, c), items)
      assert count(ItemInstance) == 0

      expected = fn key, slot, lot ->
        row(%{
          type: "gm_item_destroyed",
          account_id: id,
          character_id: c.id,
          actor_account_id: id,
          item_key: key,
          item_id: 3500,
          count: lot,
          details: %{"box" => 9, "slot" => slot}
        })
      end

      assert take(rows()) == [expected.(k1, 4, 7), expected.(k2, 1, 9)]
      assert :ok = Persistence.gm_clear_inventory(owner(id, c), [])
    end

    test "record_world_lost/3 writes world_lost with the stored map and the reason", %{id: id} do
      c = Factory.character(id, %{login_map: "Eld"})
      before = repo().get!(Persistence.Character, c.id)
      assert :ok = Persistence.record_world_lost(0, c.id, :map_lost)

      assert take(rows()) == [
               row(%{
                 type: "world_lost",
                 account_id: id,
                 character_id: c.id,
                 map: "Eld",
                 details: %{"reason" => "map_lost"}
               })
             ]

      assert repo().get!(Persistence.Character, c.id) == before
    end

    test "record_world_lost/3 stores each reason as its text", %{id: id} do
      c = Factory.character(id)
      reasons = [:entry_failed, :map_lost, :map_timeout, :not_on_map, :no_session, :ticket_dropped]
      for reason <- reasons, do: assert(:ok = Persistence.record_world_lost(0, c.id, reason))

      assert Enum.map(rows(), &{&1.type, &1.details}) ==
               Enum.map(reasons, &{"world_lost", %{"reason" => Atom.to_string(&1)}})
    end

    test "record_world_lost/3 for an unknown character writes no row and one error line", %{id: id} do
      c = Factory.character(id)
      missing = c.id + 100

      log =
        TestLog.capture(fn -> assert {:error, :not_found} = Persistence.record_world_lost(0, missing, :map_lost) end)

      assert rows() == []

      assert [_] =
               Regex.scan(~r/\[error\] Persistence: world_lost not written: character #{missing} not found/, log)

      assert length(Regex.scan(~r/\[error\]/, log)) == 1
    end
  end

  defp stones(character_id) do
    repo().one!(
      from(c in Persistence.Character, where: c.id == ^character_id, select: {c.money, c.hp_stones, c.sp_stones})
    )
  end

  describe "soul stones" do
    test "buy_soul_stones/3 writes soul_stones_bought for HP and SP", %{id: id} do
      c = Factory.character(id, %{money: 1000, hp_stones: 15, sp_stones: 9})
      assert :ok = Persistence.buy_soul_stones(owner(id, c), :hp, %{number: 4, price: 320, cen: 1000, stones: 15})
      assert :ok = Persistence.buy_soul_stones(owner(id, c), :sp, %{number: 2, price: 84, cen: 680, stones: 9})
      assert stones(c.id) == {596, 19, 11}

      assert take(rows()) == [
               row(%{
                 type: "soul_stones_bought",
                 account_id: id,
                 character_id: c.id,
                 count: 4,
                 cen_delta: -320,
                 cen_after: 680,
                 details: %{"kind" => "hp", "stones_after" => 19}
               }),
               row(%{
                 type: "soul_stones_bought",
                 account_id: id,
                 character_id: c.id,
                 count: 2,
                 cen_delta: -84,
                 cen_after: 596,
                 details: %{"kind" => "sp", "stones_after" => 11}
               })
             ]
    end

    test "use_soul_stone/3 writes soul_stone_used", %{id: id} do
      c = Factory.character(id, %{hp_stones: 15, sp_stones: 9})
      assert :ok = Persistence.use_soul_stone(owner(id, c), :hp, 15)
      assert :ok = Persistence.use_soul_stone(owner(id, c), :sp, 9)
      assert stones(c.id) == {0, 14, 8}

      assert take(rows()) == [
               row(%{
                 type: "soul_stone_used",
                 account_id: id,
                 character_id: c.id,
                 count: 1,
                 details: %{"kind" => "hp", "stones_after" => 14}
               }),
               row(%{
                 type: "soul_stone_used",
                 account_id: id,
                 character_id: c.id,
                 count: 1,
                 details: %{"kind" => "sp", "stones_after" => 8}
               })
             ]
    end

    test "a wrong expected cen or count and a deleted character are :mismatch and change nothing", %{id: id} do
      c = Factory.character(id, %{money: 1000, hp_stones: 15, sp_stones: 9})
      o = owner(id, c)
      assert {:error, :mismatch} = Persistence.buy_soul_stones(o, :hp, %{number: 1, price: 80, cen: 999, stones: 15})
      assert {:error, :mismatch} = Persistence.buy_soul_stones(o, :hp, %{number: 1, price: 80, cen: 1000, stones: 14})
      assert {:error, :mismatch} = Persistence.use_soul_stone(o, :sp, 8)
      assert {:error, :mismatch} = Persistence.use_soul_stone(%{o | account_id: id + 1}, :sp, 9)
      assert stones(c.id) == {1000, 15, 9}

      assert :ok = Persistence.delete_character(0, id, c.slot)
      repo().query!("DELETE FROM game_log")
      assert {:error, :mismatch} = Persistence.buy_soul_stones(o, :hp, %{number: 1, price: 80, cen: 1000, stones: 15})
      assert {:error, :mismatch} = Persistence.use_soul_stone(o, :hp, 15)
      assert stones(c.id) == {1000, 15, 9}
      assert rows() == []
    end
  end

  describe "item arrange" do
    test "arrange_items/3 writes item_merged and item_lot_moved with the keys, counts and into_key", %{id: id} do
      {c, owner, %{0 => a, 1 => b, 2 => d}} = stacks(id, @stacks)
      items = [Map.put(a, :to, {1, 6}), Map.put(b, :to, {0, 10}), Map.put(d, :to, :deleted)]

      logs = [
        %{type: :item_merged, key: d.key, item_id: 3500, count: 4, into_key: b.key},
        %{type: :item_lot_moved, key: a.key, item_id: 3500, count: 3, into_key: b.key}
      ]

      assert :ok = Persistence.arrange_items(owner, items, logs)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 3500, 10}, {9, 1, 3500, 6}]

      assert take(rows()) == [
               row(%{
                 type: "item_merged",
                 account_id: id,
                 character_id: c.id,
                 item_key: d.key,
                 item_id: 3500,
                 count: 4,
                 details: %{"into_key" => b.key}
               }),
               row(%{
                 type: "item_lot_moved",
                 account_id: id,
                 character_id: c.id,
                 item_key: a.key,
                 item_id: 3500,
                 count: 3,
                 details: %{"into_key" => b.key}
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
      {_c, owner, instance} = stored_item(id, 5)
      assert :ok = Persistence.drop_item(owner, instance, "RouN")
      assert :ok = Persistence.return_dropped_item(owner, instance, "RouN")
      assert :ok = Persistence.destroy_item(owner, instance, "RouN")
      assert :ok = Persistence.pick_up_item(owner, instance, :cell, "RouN")
      s = Factory.character(id, %{slot: 3, name: "Stones", money: 100, hp_stones: 1})
      assert :ok = Persistence.buy_soul_stones(owner(id, s), :hp, %{number: 1, price: 80, cen: 100, stones: 1})
      assert :ok = Persistence.use_soul_stone(owner(id, s), :hp, 2)
      assert stones(s.id) == {20, 1, 0}

      c = Factory.character(id, %{slot: 1, name: "Shop", money: 1000})
      assert {:ok, key} = Persistence.buy_item(purchase(owner(id, c), {1000, 931}, 751, 1, new_cell(0)))
      assert :ok = Persistence.sell_item(sale(owner(id, c), {931, 946}, 751, 1, %{key: key, slot: 0, lot: 1}))
      assert Factory.cen(c.id) == 946

      assert {:ok, _} =
               Persistence.buy_back_item(
                 back(
                   owner(id, c),
                   {946, 931},
                   751,
                   1,
                   key,
                   {:create, %{key: key, slot: 0, upgrade: 0, expires_at: nil, attributes: %{"option_flag" => 1}}}
                 )
               )

      assert Factory.cen(c.id) == 931

      r = Factory.character(id, %{slot: 0, name: "Ren"})
      assert :ok = Persistence.grant_rename_right(owner(r), rename_item(r, 1), false)
      assert :ok = Persistence.rename_character_by_right(0, id, 0, "Renamed")
      assert %{name: "Renamed", rename_right: false} = repo().get!(Persistence.Character, r.id)

      {_key, used} = potion(c, 1)
      assert :ok = Persistence.use_item(used)
      {_key, used} = potion(c, 1)
      assert :ok = Persistence.use_item(used)
      assert rows() == []
    end

    test "the GM item operations succeed and write no row", %{id: id} do
      log_off()
      c = Factory.character(id, %{money: 5})
      assert {:ok, %{slot: 0}} = Persistence.gm_create_item(owner(id, c), potion(0))
      assert {:ok, 10} = Persistence.gm_add_cen(owner(id, c), 5, 5)
      key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id, select: i.id))
      assert :ok = Persistence.gm_clear_inventory(owner(id, c), [%{key: key, slot: 0, item_id: 3500, lot: 10}])
      assert rows() == []
      assert {count(ItemInstance), Factory.cen(c.id)} == {0, 10}
    end

    test "remove_items/3 succeeds and writes no row", %{id: id} do
      log_off()
      c = Factory.character(id)
      a = stored(c, 9, 0, ~U[2020-01-01 00:00:00Z])
      b = stored(c, 9, 1, nil)
      assert :ok = Persistence.remove_items(owner(id, c), :expired, [a])
      assert :ok = Persistence.remove_items(owner(id, c), :kq, [b])
      assert {count(ItemInstance), rows()} == {0, []}
    end

    test "the item moves succeed and write no row", %{id: id} do
      log_off()
      {c, owner, %{0 => a, 1 => b, 2 => d}} = stacks(id, @stacks)
      assert :ok = Persistence.merge_items(owner, d, b, 3500)
      b = %{b | lot: 10}
      assert :ok = Persistence.move_item_lot(owner, a, b, 3500, 3)
      assert {:ok, _key} = Persistence.split_item(owner, %{a | lot: 7}, {9, 9}, 3500, 2)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 3500, 5}, {9, 1, 3500, 13}, {9, 9, 3500, 2}]
      assert rows() == []
    end

    test "change_equipment/3 succeeds and writes no row", %{id: id} do
      log_off()
      {c, owner, %{0 => a}} = stacks(id, @stacks)
      assert :ok = Persistence.change_equipment(owner, [%{held: a, item_id: 3500, to: {8, 12}}], :none)
      assert Factory.item_instances({:character, c.id}) == [{8, 12, 3500, 10}, {9, 1, 3500, 6}, {9, 2, 3500, 4}]
      assert rows() == []
    end

    test "arrange_items/3 succeeds and writes no row", %{id: id} do
      log_off()
      {c, owner, %{0 => a, 1 => b, 2 => d}} = stacks(id, @stacks)
      items = [Map.put(a, :to, {1, 10}), Map.put(b, :to, {0, 10}), Map.put(d, :to, :deleted)]
      logs = [%{type: :item_merged, key: d.key, item_id: 3500, count: 4, into_key: b.key}]
      assert :ok = Persistence.arrange_items(owner, items, logs)
      assert Factory.item_instances({:character, c.id}) == [{9, 0, 3500, 10}, {9, 1, 3500, 10}]
      assert rows() == []
    end

    test "record_world_lost/3 succeeds and writes no row", %{id: id} do
      log_off()
      c = Factory.character(id)
      assert :ok = Persistence.record_world_lost(0, c.id, :map_lost)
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

    test "use_item/1", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Potion"})
      {_key, used} = potion(c, 13)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.use_item(used) end)
      assert_failed(log, "use_item")
      assert Factory.item_instances({:character, c.id}) == [{9, 3, 3500, 13}]
    end

    test "delete_character/3", %{id: id} do
      Factory.character(id, %{slot: 4, name: "Kept"})
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.delete_character(0, id, 4) end)
      assert_failed(log, "delete_character")
      assert {:ok, [%{name: "Kept"}]} = Persistence.list_characters(0, id)
    end

    test "grant_rename_right/3", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Ren"})
      item = rename_item(c, 2)
      table_off()

      log =
        TestLog.capture(fn -> assert {:error, :database} = Persistence.grant_rename_right(owner(c), item, false) end)

      assert_failed(log, "grant_rename_right")
      assert %{rename_right: false} = repo().get!(Persistence.Character, c.id)
      assert Factory.item_instances({:character, c.id}) == [{9, 3, 30_175, 2}]
    end

    test "rename_character_by_right/4", %{id: id} do
      c = Factory.character(id, %{slot: 4, name: "Ren", rename_right: true})
      table_off()

      log =
        TestLog.capture(fn ->
          assert {:error, :database} = Persistence.rename_character_by_right(0, id, 4, "Renamed")
        end)

      assert_failed(log, "rename_character_by_right")
      assert %{name: "Ren", rename_right: true} = repo().get!(Persistence.Character, c.id)
    end

    test "load_character/3", %{id: id} do
      c = Factory.character(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.load_character(0, id, c.id) end)
      assert_failed(log, "load_character")
    end

    test "gm_create_item/2", %{id: id} do
      c = Factory.character(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.gm_create_item(owner(id, c), potion(0)) end)
      assert_failed(log, "gm_create_item")
      assert count(ItemInstance) == 0
    end

    test "gm_add_cen/3", %{id: id} do
      c = Factory.character(id, %{money: 5})
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.gm_add_cen(owner(id, c), 5, 100) end)
      assert_failed(log, "gm_add_cen")
      assert Factory.cen(c.id) == 5
    end

    test "gm_clear_inventory/2", %{id: id} do
      c = Factory.character(id)
      key = seed(c, 0, 3500, 10)
      table_off()
      items = [%{key: key, slot: 0, item_id: 3500, lot: 10}]
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.gm_clear_inventory(owner(id, c), items) end)
      assert_failed(log, "gm_clear_inventory")
      assert count(ItemInstance) == 1
    end

    test "remove_items/3", %{id: id} do
      c = Factory.character(id)
      a = stored(c, 9, 0, nil)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.remove_items(owner(id, c), :kq, [a]) end)
      assert_failed(log, "remove_items")
      assert count(ItemInstance) == 1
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

    test "pick_up_item/4", %{id: id} do
      {_c, owner, instance} = stored_item(id)
      :ok = Persistence.drop_item(owner, instance, "RouN")
      table_off()

      log =
        TestLog.capture(fn -> assert {:error, :database} = Persistence.pick_up_item(owner, instance, :cell, "RouN") end)

      assert_failed(log, "pick_up_item")
      assert count(ItemInstance) == 0
    end

    test "destroy_item/3", %{id: id} do
      {_c, owner, instance} = stored_item(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.destroy_item(owner, instance, "RouN") end)
      assert_failed(log, "destroy_item")
      assert count(ItemInstance) == 1
    end

    test "buy_soul_stones/3", %{id: id} do
      c = Factory.character(id, %{money: 1000, hp_stones: 15})
      table_off()
      purchase = %{number: 1, price: 80, cen: 1000, stones: 15}

      log =
        TestLog.capture(fn -> assert {:error, :database} = Persistence.buy_soul_stones(owner(id, c), :hp, purchase) end)

      assert_failed(log, "buy_soul_stones")
      assert stones(c.id) == {1000, 15, 0}
    end

    test "use_soul_stone/3", %{id: id} do
      c = Factory.character(id, %{sp_stones: 9})
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.use_soul_stone(owner(id, c), :sp, 9) end)
      assert_failed(log, "use_soul_stone")
      assert stones(c.id) == {0, 0, 9}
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

    test "buy_back_item/1", %{id: id} do
      c = Factory.character(id, %{money: 1000})
      stack = seed(c, 5, 3500, 4)
      table_off()

      log =
        TestLog.capture(fn ->
          assert {:error, :database} =
                   Persistence.buy_back_item(back(owner(id, c), {1000, 931}, 751, 1, 77, new_cell(0)))

          target = {:stack, %{key: stack, slot: 5, lot: 4}}
          assert {:error, :database} = Persistence.buy_back_item(back(owner(id, c), {1000, 994}, 3500, 6, 77, target))
        end)

      assert [_, _] = Regex.scan(~r/\[error\] Persistence: the database failed in buy_back_item:/, log)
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

    test "merge_items/4", %{id: id} do
      {c, owner, %{1 => b, 2 => d}} = stacks(id, @stacks)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.merge_items(owner, d, b, 3500) end)
      assert_failed(log, "merge_items")
      assert Factory.item_instances({:character, c.id}) == @stored
    end

    test "move_item_lot/5", %{id: id} do
      {c, owner, %{0 => a, 1 => b}} = stacks(id, @stacks)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.move_item_lot(owner, a, b, 3500, 3) end)
      assert_failed(log, "move_item_lot")
      assert Factory.item_instances({:character, c.id}) == @stored
    end

    test "split_item/5", %{id: id} do
      {c, owner, %{0 => a}} = stacks(id, @stacks)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.split_item(owner, a, {9, 9}, 3500, 2) end)
      assert_failed(log, "split_item")
      assert Factory.item_instances({:character, c.id}) == @stored
      assert count(ItemInstance) == 3
    end

    test "change_equipment/3", %{id: id} do
      {c, owner, %{0 => a}} = stacks(id, @stacks)
      table_off()

      log =
        TestLog.capture(fn ->
          assert {:error, :database} =
                   Persistence.change_equipment(owner, [%{held: a, item_id: 3500, to: {8, 12}}], :none)
        end)

      assert_failed(log, "change_equipment")
      assert Factory.item_instances({:character, c.id}) == @stored
    end

    test "arrange_items/3", %{id: id} do
      {c, owner, %{0 => a, 1 => b, 2 => d}} = stacks(id, @stacks)
      table_off()
      items = [Map.put(a, :to, {1, 10}), Map.put(b, :to, {0, 6}), Map.put(d, :to, :deleted)]
      logs = [%{type: :item_merged, key: d.key, item_id: 3500, count: 4, into_key: b.key}]
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.arrange_items(owner, items, logs) end)
      assert_failed(log, "arrange_items")
      assert Factory.item_instances({:character, c.id}) == @stored
    end

    test "record_world_lost/3", %{id: id} do
      c = Factory.character(id)
      table_off()
      log = TestLog.capture(fn -> assert {:error, :database} = Persistence.record_world_lost(0, c.id, :map_lost) end)
      assert_failed(log, "record_world_lost")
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
