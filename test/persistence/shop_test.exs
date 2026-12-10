defmodule Persistence.ShopTest do
  # Persistence.buy_item/1 and Persistence.sell_item/1: their effects and their mismatches.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.Character
  alias Persistence.GameLog
  alias Persistence.ItemInstance

  setup do
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    {:ok, id} = Persistence.create_account("shop", "pw")
    c = Factory.character(id, %{name: "Shop", money: 1000})
    owner = %{world_id: 0, account_id: id, character_id: c.id}
    %{c: c, owner: owner}
  end

  defp repo, do: Persistence.Repo.active()

  defp seed(c, slot, item_id, lot) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})

    repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id and i.slot == ^slot, select: i.id))
  end

  defp snapshot do
    {repo().all(from(i in ItemInstance, order_by: i.id)), repo().all(from(c in Character, order_by: c.id)),
     repo().aggregate(GameLog, :count)}
  end

  defp purchase(owner, expected, new, item_id, lot, target),
    do: %{
      owner: owner,
      cen: %{expected: expected, new: new},
      map: "RouN",
      merchant: "RouSmithJames",
      item_id: item_id,
      lot: lot,
      target: target
    }

  defp sale(owner, expected, new, item_id, lot, instance),
    do: %{
      owner: owner,
      cen: %{expected: expected, new: new},
      map: "RouN",
      merchant: "RouItemMctPey",
      item_id: item_id,
      lot: lot,
      instance: instance
    }

  defp back(owner, expected, new, item_id, lot, sold_key, target),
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

  defp create(slot), do: {:create, %{slot: slot, upgrade: 0, expires_at: nil, attributes: %{"option_flag" => 1}}}

  test "buy_item/1 into a new cell: cen, the row with its stored attribute", %{c: c, owner: owner} do
    assert {:ok, key} = Persistence.buy_item(purchase(owner, 1000, 931, 751, 1, create(4)))
    assert Factory.cen(c.id) == 931
    row = repo().get!(ItemInstance, key)

    assert {row.character_id, row.box, row.slot, row.item_id, row.lot, row.attributes} ==
             {c.id, 9, 4, 751, 1, %{"option_flag" => 1}}
  end

  test "buy_item/1 onto a stack: the lot grows", %{c: c, owner: owner} do
    key = seed(c, 2, 3500, 4)
    stack = {:stack, %{key: key, slot: 2, lot: 4}}
    assert {:ok, ^key} = Persistence.buy_item(purchase(owner, 1000, 994, 3500, 6, stack))
    assert Factory.cen(c.id) == 994
    assert Factory.item_instances({:character, c.id}) == [{9, 2, 3500, 10}]
  end

  test "sell_item/1 whole and part", %{c: c, owner: owner} do
    whole = seed(c, 0, 3000, 1)
    part = seed(c, 1, 3500, 8)

    assert :ok = Persistence.sell_item(sale(owner, 1000, 1003, 3000, 1, %{key: whole, slot: 0, lot: 1}))
    assert :ok = Persistence.sell_item(sale(owner, 1003, 1009, 3500, 1, %{key: part, slot: 1, lot: 8}))
    assert Factory.cen(c.id) == 1009
    assert Factory.item_instances({:character, c.id}) == [{9, 1, 3500, 7}]
  end

  test "sell_item/1 of a lot above the instance's raises", %{c: c, owner: owner} do
    key = seed(c, 0, 3500, 2)

    assert_raise ArgumentError, fn ->
      Persistence.sell_item(sale(owner, 1000, 1018, 3500, 3, %{key: key, slot: 0, lot: 2}))
    end
  end

  test "buy_back_item/1 creates the instance under its old key", %{c: c, owner: owner} do
    target = {:create, %{key: 4242, slot: 0, upgrade: 0, expires_at: nil, attributes: %{}}}
    assert {:ok, 4242} = Persistence.buy_back_item(back(owner, 1000, 994, 3500, 6, 4242, target))
    assert Factory.cen(c.id) == 994
    assert Factory.item_instances({:character, c.id}) == [{9, 0, 3500, 6}]
    assert repo().get!(ItemInstance, 4242).character_id == c.id
  end

  test "buy_back_item/1 creates the instance under a new key", %{c: c, owner: owner} do
    target = {:create, %{slot: 2, upgrade: 0, expires_at: nil, attributes: %{}}}
    assert {:ok, key} = Persistence.buy_back_item(back(owner, 1000, 994, 3500, 6, 4242, target))
    assert key != 4242
    assert repo().get!(ItemInstance, key).slot == 2
    assert Factory.item_instances({:character, c.id}) == [{9, 2, 3500, 6}]
  end

  test "buy_back_item/1 onto a stack: the lot grows", %{c: c, owner: owner} do
    key = seed(c, 2, 3500, 4)
    stack = {:stack, %{key: key, slot: 2, lot: 4}}
    assert {:ok, ^key} = Persistence.buy_back_item(back(owner, 1000, 994, 3500, 6, 4242, stack))
    assert Factory.cen(c.id) == 994
    assert Factory.item_instances({:character, c.id}) == [{9, 2, 3500, 10}]
  end

  describe "a mismatch of buy_back_item/1 changes nothing" do
    test "a wrong expected cen", %{owner: owner} do
      before = snapshot()
      target = {:create, %{slot: 0, upgrade: 0, expires_at: nil, attributes: %{}}}
      assert {:error, :mismatch} = Persistence.buy_back_item(back(owner, 999, 993, 3500, 6, 1, target))
      assert snapshot() == before
    end

    test "an occupied cell", %{c: c, owner: owner} do
      _ = seed(c, 0, 3000, 1)
      before = snapshot()
      target = {:create, %{slot: 0, upgrade: 0, expires_at: nil, attributes: %{}}}
      assert {:error, :mismatch} = Persistence.buy_back_item(back(owner, 1000, 994, 3500, 6, 1, target))
      assert snapshot() == before
    end

    test "a taken key", %{c: c, owner: owner} do
      key = seed(c, 1, 3000, 1)
      before = snapshot()
      target = {:create, %{key: key, slot: 0, upgrade: 0, expires_at: nil, attributes: %{}}}
      assert {:error, :mismatch} = Persistence.buy_back_item(back(owner, 1000, 994, 3500, 6, key, target))
      assert snapshot() == before
    end

    test "a stack whose stored lot differs", %{c: c, owner: owner} do
      key = seed(c, 2, 3500, 5)
      before = snapshot()
      stack = {:stack, %{key: key, slot: 2, lot: 4}}
      assert {:error, :mismatch} = Persistence.buy_back_item(back(owner, 1000, 994, 3500, 6, 1, stack))
      assert snapshot() == before
    end
  end

  describe "a mismatch changes nothing" do
    test "a wrong expected cen", %{owner: owner} do
      before = snapshot()
      assert {:error, :mismatch} = Persistence.buy_item(purchase(owner, 999, 930, 751, 1, create(0)))
      assert snapshot() == before
    end

    test "an occupied target cell", %{c: c, owner: owner} do
      _ = seed(c, 0, 3000, 1)
      before = snapshot()
      assert {:error, :mismatch} = Persistence.buy_item(purchase(owner, 1000, 931, 751, 1, create(0)))
      assert snapshot() == before
    end

    test "a stack whose stored lot differs", %{c: c, owner: owner} do
      key = seed(c, 2, 3500, 5)
      before = snapshot()
      stack = {:stack, %{key: key, slot: 2, lot: 4}}
      assert {:error, :mismatch} = Persistence.buy_item(purchase(owner, 1000, 994, 3500, 6, stack))
      assert snapshot() == before
    end

    test "a sold instance whose stored lot differs", %{c: c, owner: owner} do
      key = seed(c, 1, 3500, 8)
      before = snapshot()
      assert {:error, :mismatch} = Persistence.sell_item(sale(owner, 1000, 1006, 3500, 1, %{key: key, slot: 1, lot: 7}))
      assert snapshot() == before
    end

    test "a sold instance that is gone", %{c: c, owner: owner} do
      key = seed(c, 1, 3000, 1)
      repo().delete_all(ItemInstance)
      before = snapshot()
      assert {:error, :mismatch} = Persistence.sell_item(sale(owner, 1000, 1003, 3000, 1, %{key: key, slot: 1, lot: 1}))
      assert snapshot() == before
      assert Factory.cen(c.id) == 1000
    end
  end
end
