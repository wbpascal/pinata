defmodule Persistence.EquipmentChangeTest do
  # Persistence.change_equipment/3: the equipment changes of one transaction and their game log rows `item_moved`.
  # A test of the inside of the boundary: it may call `Persistence.Repo.active/0`.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.GameLog
  alias Persistence.ItemInstance

  setup do
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("wearer", "pw")
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_794_733_600_925_868)
    on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)

    c = Factory.character(uid, %{name: "Wearer"})
    %{c: c, owner: %{world_id: c.world_id, account_id: uid, character_id: c.id}}
  end

  defp repo, do: Persistence.Repo.active()

  # seeds {box, slot, item_id} (lot 1); the held instances by cell
  defp seed!(c, seeds) do
    for {box, slot, item_id} <- seeds do
      Factory.item_instance(%{owner: {:character, c.id}, box: box, slot: slot, item_id: item_id, lot: 1, attr: nil})
    end

    held(c)
  end

  defp held(c) do
    {:ok, %{instances: rows}} = Persistence.load_items(c.world_id, c.account_id, c.id)
    Map.new(rows, &{{&1.box, &1.slot}, Map.take(&1, [:key, :box, :slot, :lot])})
  end

  defp cells(c), do: Factory.item_instances({:character, c.id})

  defp move(held, item_id, to), do: %{held: held, item_id: item_id, to: to}

  defp log_rows do
    repo().all(
      from(g in GameLog,
        order_by: g.id,
        select: %{
          account_id: g.account_id,
          character_id: g.character_id,
          type: g.type,
          item_key: g.item_key,
          item_id: g.item_id,
          count: g.count,
          details: g.details
        }
      )
    )
  end

  defp details(from, to) do
    {from_box, from_slot} = from
    {to_box, to_slot} = to
    %{"from_box" => from_box, "from_slot" => from_slot, "to_box" => to_box, "to_slot" => to_slot}
  end

  defp attributes(key), do: repo().one!(from(i in ItemInstance, where: i.id == ^key, select: i.attributes))

  test "an equip into an empty slot moves the item, binds it and writes one row", %{c: c, owner: owner} do
    %{{9, 1} => sword} = seed!(c, [{9, 1, 250}])
    bound = %{"bound" => true}

    assert Persistence.change_equipment(owner, [move(sword, 250, {8, 12})], {sword.key, bound}) == :ok
    assert cells(c) == [{8, 12, 250, 1}]
    assert attributes(sword.key) == bound

    assert log_rows() == [
             %{
               account_id: owner.account_id,
               character_id: c.id,
               type: "item_moved",
               item_key: sword.key,
               item_id: 250,
               count: 1,
               details: details({9, 1}, {8, 12})
             }
           ]
  end

  test "an equip without a bind leaves the attributes", %{c: c, owner: owner} do
    %{{9, 1} => sword} = seed!(c, [{9, 1, 250}])
    before = attributes(sword.key)
    assert Persistence.change_equipment(owner, [move(sword, 250, {8, 12})], :none) == :ok
    assert attributes(sword.key) == before
    assert length(log_rows()) == 1
  end

  test "an equip that replaces a piece exchanges the cells, in either key order", %{c: c, owner: owner} do
    for {inv_first?, bind_key?} <- [{true, true}, {false, false}] do
      repo().query!("DELETE FROM game_log")
      for i <- repo().all(from(i in ItemInstance, where: i.character_id == ^c.id)), do: repo().delete!(i)

      seeds = if inv_first?, do: [{9, 1, 250}, {8, 12, 352}], else: [{8, 12, 352}, {9, 1, 250}]
      held = seed!(c, seeds)
      %{{9, 1} => sword, {8, 12} => axe} = held
      assert sword.key < axe.key == inv_first?

      bind = if bind_key?, do: {sword.key, %{"bound" => true}}, else: :none
      moves = [move(sword, 250, {8, 12}), move(axe, 352, {9, 1})]

      assert Persistence.change_equipment(owner, moves, bind) == :ok
      assert cells(c) == [{8, 12, 250, 1}, {9, 1, 352, 1}]
      assert %{{8, 12} => %{key: k1}, {9, 1} => %{key: k2}} = held(c)
      assert {k1, k2} == {sword.key, axe.key}
      if bind_key?, do: assert(attributes(sword.key) == %{"bound" => true})

      assert Enum.sort_by(log_rows(), & &1.item_key) ==
               Enum.sort_by(
                 [
                   %{
                     account_id: owner.account_id,
                     character_id: c.id,
                     type: "item_moved",
                     item_key: sword.key,
                     item_id: 250,
                     count: 1,
                     details: details({9, 1}, {8, 12})
                   },
                   %{
                     account_id: owner.account_id,
                     character_id: c.id,
                     type: "item_moved",
                     item_key: axe.key,
                     item_id: 352,
                     count: 1,
                     details: details({8, 12}, {9, 1})
                   }
                 ],
                 & &1.item_key
               )
    end
  end

  test "the two-hander moves three instances and writes three rows", %{c: c, owner: owner} do
    %{{9, 2} => axe, {8, 12} => sword, {8, 10} => shield} = seed!(c, [{8, 10, 200}, {8, 12, 250}, {9, 2, 352}])

    moves = [move(axe, 352, {8, 12}), move(sword, 250, {9, 2}), move(shield, 200, {9, 0})]
    assert Persistence.change_equipment(owner, moves, :none) == :ok
    assert cells(c) == [{8, 12, 352, 1}, {9, 0, 200, 1}, {9, 2, 250, 1}]

    rows = log_rows()
    assert length(rows) == 3
    assert Enum.all?(rows, &(&1.type == "item_moved" and &1.count == 1))
    assert Enum.map(rows, & &1.item_key) == Enum.sort([axe.key, sword.key, shield.key])

    assert Enum.find(rows, &(&1.item_key == shield.key)).details == details({8, 10}, {9, 0})
  end

  test "an unequip moves the item to an empty inventory cell and writes one row", %{c: c, owner: owner} do
    %{{8, 10} => shield} = seed!(c, [{8, 10, 200}])
    assert Persistence.change_equipment(owner, [move(shield, 200, {9, 5})], :none) == :ok
    assert cells(c) == [{9, 5, 200, 1}]

    assert log_rows() == [
             %{
               account_id: owner.account_id,
               character_id: c.id,
               type: "item_moved",
               item_key: shield.key,
               item_id: 200,
               count: 1,
               details: details({8, 10}, {9, 5})
             }
           ]
  end

  test "a mismatch writes nothing", %{c: c, owner: owner} do
    %{{9, 1} => sword, {8, 12} => axe} = seed!(c, [{9, 1, 250}, {8, 12, 352}])
    stale = %{sword | slot: 7}

    assert Persistence.change_equipment(owner, [move(stale, 250, {8, 12})], {sword.key, %{"bound" => true}}) ==
             {:error, :mismatch}

    # the target cell is taken
    assert Persistence.change_equipment(owner, [move(sword, 250, {8, 12})], :none) == {:error, :mismatch}

    # the second statement of an exchange fails: the first is rolled back
    moves = [move(sword, 250, {8, 12}), move(%{axe | lot: 9}, 352, {9, 1})]
    assert Persistence.change_equipment(owner, moves, :none) == {:error, :mismatch}

    assert cells(c) == [{8, 12, 352, 1}, {9, 1, 250, 1}]
    assert log_rows() == []
  end
end
