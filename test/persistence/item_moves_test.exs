defmodule Persistence.ItemMovesTest do
  # The item move operations of Persistence (move, exchange, merge, split-and-merge, split) and their game log rows.
  # Tests of the inside of the boundary: they may call `Persistence.Repo.active/0`.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.GameLog

  setup do
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("mover", "pw")
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_794_733_600_925_868)
    on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)

    c = Factory.character(uid, %{name: "Mover"})
    %{c: c, owner: %{world_id: c.world_id, account_id: uid, character_id: c.id}}
  end

  defp repo, do: Persistence.Repo.active()

  # seeds {slot, item_id, lot} into box 9; the held instances by slot
  defp seed!(c, seeds) do
    for {slot, item_id, lot} <- seeds do
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    held(c)
  end

  defp held(c) do
    {:ok, %{instances: rows}} = Persistence.load_items(c.world_id, c.account_id, c.id)
    Map.new(rows, &{&1.slot, Map.take(&1, [:key, :box, :slot, :lot, :item_id])})
  end

  defp cells(c), do: Factory.item_instances({:character, c.id})

  defp log_rows do
    repo().all(
      from(g in GameLog,
        order_by: g.id,
        select: %{
          type: g.type,
          account_id: g.account_id,
          character_id: g.character_id,
          item_key: g.item_key,
          item_id: g.item_id,
          count: g.count,
          map: g.map,
          details: g.details,
          logged_at: g.logged_at
        }
      )
    )
  end

  defp stale(held), do: %{held | lot: held.lot + 1}

  test "move_item/3 moves the instance and writes no game log row", %{c: c, owner: owner} do
    %{0 => a} = seed!(c, [{0, 3500, 10}])
    assert Persistence.move_item(owner, a, {9, 5}) == :ok
    assert cells(c) == [{9, 5, 3500, 10}]
    assert %{5 => %{key: key}} = held(c)
    assert key == a.key
    assert log_rows() == []

    assert Persistence.move_item(owner, stale(%{a | slot: 5}), {9, 6}) == {:error, :mismatch}
    assert cells(c) == [{9, 5, 3500, 10}]
    assert log_rows() == []
  end

  test "move_item/3 to an occupied cell is a mismatch", %{c: c, owner: owner} do
    %{0 => a} = seed!(c, [{0, 3500, 10}, {1, 1250, 1}])
    assert Persistence.move_item(owner, a, {9, 1}) == {:error, :mismatch}
    assert cells(c) == [{9, 0, 3500, 10}, {9, 1, 1250, 1}]
  end

  test "exchange_items/3: the keys travel with the instances, in either argument order; no row", %{c: c, owner: owner} do
    %{0 => a, 1 => b} = seed!(c, [{0, 3500, 10}, {1, 1250, 1}])
    assert a.key < b.key

    assert Persistence.exchange_items(owner, a, b) == :ok
    assert cells(c) == [{9, 0, 1250, 1}, {9, 1, 3500, 10}]
    assert %{0 => %{key: kb}, 1 => %{key: ka}} = held(c)
    assert {ka, kb} == {a.key, b.key}
    refute repo().exists?(from(i in Persistence.ItemInstance, where: i.slot == -1))

    # the first argument has the higher key now
    %{0 => b2, 1 => a2} = held(c)
    assert Persistence.exchange_items(owner, b2, a2) == :ok
    assert cells(c) == [{9, 0, 3500, 10}, {9, 1, 1250, 1}]
    assert %{0 => %{key: ^ka}, 1 => %{key: ^kb}} = held(c)
    refute repo().exists?(from(i in Persistence.ItemInstance, where: i.slot == -1))
    assert log_rows() == []

    %{0 => a3, 1 => b3} = held(c)
    assert Persistence.exchange_items(owner, a3, stale(b3)) == {:error, :mismatch}
    assert cells(c) == [{9, 0, 3500, 10}, {9, 1, 1250, 1}]
    assert log_rows() == []
  end

  test "merge_items/4 deletes the source, adds its lot to the target and writes item_merged", %{c: c, owner: owner} do
    %{0 => target, 9 => source} = seed!(c, [{0, 3500, 6}, {9, 3500, 4}])
    assert Persistence.merge_items(owner, source, target, 3500) == :ok
    assert cells(c) == [{9, 0, 3500, 10}]

    assert [row] = log_rows()

    assert row == %{
             type: "item_merged",
             account_id: owner.account_id,
             character_id: c.id,
             item_key: source.key,
             item_id: 3500,
             count: 4,
             map: nil,
             details: %{"into_key" => target.key},
             logged_at: ~U[2026-11-15 09:06:40Z]
           }
  end

  test "merge_items/4 with a stale lot writes nothing", %{c: c, owner: owner} do
    %{0 => target, 9 => source} = seed!(c, [{0, 3500, 6}, {9, 3500, 4}])
    # the lower key is the target: its statement runs first and the source's stale lot fails second
    assert Persistence.merge_items(owner, stale(source), target, 3500) == {:error, :mismatch}
    assert cells(c) == [{9, 0, 3500, 6}, {9, 9, 3500, 4}]
    assert log_rows() == []
  end

  test "move_item_lot/5 moves part of the source onto the target and writes item_lot_moved", %{c: c, owner: owner} do
    %{0 => target, 1 => source} = seed!(c, [{0, 3500, 40}, {1, 3500, 30}])
    assert Persistence.move_item_lot(owner, source, target, 3500, 10) == :ok
    assert cells(c) == [{9, 0, 3500, 50}, {9, 1, 3500, 20}]

    assert log_rows() == [
             %{
               type: "item_lot_moved",
               account_id: owner.account_id,
               character_id: c.id,
               item_key: source.key,
               item_id: 3500,
               count: 10,
               map: nil,
               details: %{"into_key" => target.key},
               logged_at: ~U[2026-11-15 09:06:40Z]
             }
           ]

    held = held(c)
    assert Persistence.move_item_lot(owner, held[1], stale(held[0]), 3500, 5) == {:error, :mismatch}
    assert cells(c) == [{9, 0, 3500, 50}, {9, 1, 3500, 20}]
    assert length(log_rows()) == 1
  end

  test "split_item/5 creates the new instance, returns its key and writes item_split", %{c: c, owner: owner} do
    %{0 => source} = seed!(c, [{0, 3500, 10}])
    assert {:ok, key} = Persistence.split_item(owner, source, {9, 9}, 3500, 4)
    assert cells(c) == [{9, 0, 3500, 6}, {9, 9, 3500, 4}]
    assert %{9 => %{key: ^key}} = held(c)

    new = repo().get!(Persistence.ItemInstance, key)
    assert {new.upgrade, new.expires_at, new.attributes} == {0, nil, %{}}

    assert log_rows() == [
             %{
               type: "item_split",
               account_id: owner.account_id,
               character_id: c.id,
               item_key: key,
               item_id: 3500,
               count: 4,
               map: nil,
               details: %{"from_key" => source.key, "box" => 9, "slot" => 9},
               logged_at: ~U[2026-11-15 09:06:40Z]
             }
           ]

    assert Persistence.split_item(owner, stale(held(c)[0]), {9, 10}, 3500, 2) == {:error, :mismatch}
    assert Persistence.split_item(owner, held(c)[0], {9, 9}, 3500, 2) == {:error, :mismatch}
    assert cells(c) == [{9, 0, 3500, 6}, {9, 9, 3500, 4}]
    assert length(log_rows()) == 1
  end

  # -- the account storage (box 6): an instance without a character, in the world and account of the owner

  defp stored!(c, seeds) do
    for {slot, item_id, lot} <- seeds do
      Factory.item_instance(%{
        owner: {:account, c.account_id},
        box: 6,
        slot: slot,
        item_id: item_id,
        lot: lot,
        attr: nil
      })
    end

    {:ok, %{instances: rows}} = Persistence.load_account_storage(c.world_id, c.account_id)
    Map.new(rows, &{&1.slot, Map.take(&1, [:key, :box, :slot, :lot, :item_id])})
  end

  defp storage(c), do: Factory.item_instances({:account, c.account_id})

  defp storage_rows(c) do
    repo().all(
      from(i in Persistence.ItemInstance,
        where: i.account_id == ^c.account_id and i.box == 6,
        order_by: i.slot,
        select: {i.slot, i.character_id}
      )
    )
  end

  test "move_item/3 into the storage and out of it: character_id is nil exactly in box 6, one item_moved row",
       %{c: c, owner: owner} do
    %{0 => a} = seed!(c, [{0, 3500, 10}])

    assert Persistence.move_item(owner, a, {6, 3}) == :ok
    assert cells(c) == []
    assert storage(c) == [{6, 3, 3500, 10}]
    assert storage_rows(c) == [{3, nil}]

    assert [
             %{
               type: "item_moved",
               character_id: character_id,
               account_id: account_id,
               item_key: key,
               item_id: 3500,
               count: 10,
               details: %{"from_box" => 9, "from_slot" => 0, "box" => 6, "slot" => 3}
             }
           ] = log_rows()

    assert {character_id, account_id, key} == {c.id, c.account_id, a.key}

    assert %{3 => in_storage} = stored!(c, [])
    assert Persistence.move_item(owner, in_storage, {9, 7}) == :ok
    assert cells(c) == [{9, 7, 3500, 10}]
    assert storage(c) == []

    assert [_first, %{type: "item_moved", details: %{"from_box" => 6, "from_slot" => 3, "box" => 9, "slot" => 7}}] =
             log_rows()
  end

  test "move_item/3 inside the storage writes no row; into an occupied storage cell is a mismatch",
       %{c: c, owner: owner} do
    %{0 => a, 1 => b} = stored!(c, [{0, 3500, 10}, {1, 1250, 1}])
    assert Persistence.move_item(owner, a, {6, 5}) == :ok
    assert storage(c) == [{6, 1, 1250, 1}, {6, 5, 3500, 10}]
    assert log_rows() == []

    %{0 => item} = seed!(c, [{0, 3500, 1}])
    assert Persistence.move_item(owner, item, {6, 1}) == {:error, :mismatch}
    assert cells(c) == [{9, 0, 3500, 1}]
    assert storage(c) == [{6, 1, 1250, 1}, {6, 5, 3500, 10}]
    assert b.slot == 1
    assert log_rows() == []
  end

  test "exchange_items/3 between the boxes writes two item_moved rows, in key order", %{c: c, owner: owner} do
    %{0 => a} = seed!(c, [{0, 3500, 10}])
    %{4 => b} = stored!(c, [{4, 1250, 1}])
    assert a.key < b.key

    assert Persistence.exchange_items(owner, b, a) == :ok
    assert cells(c) == [{9, 0, 1250, 1}]
    assert storage(c) == [{6, 4, 3500, 10}]
    assert storage_rows(c) == [{4, nil}]

    assert [
             %{
               type: "item_moved",
               item_key: first,
               details: %{"from_box" => 9, "from_slot" => 0, "box" => 6, "slot" => 4}
             },
             %{
               type: "item_moved",
               item_key: second,
               details: %{"from_box" => 6, "from_slot" => 4, "box" => 9, "slot" => 0}
             }
           ] = log_rows()

    assert {first, second} == {a.key, b.key}
  end

  test "merge_items/4, move_item_lot/5 and split_item/5 across the boxes write their usual rows",
       %{c: c, owner: owner} do
    %{0 => a, 1 => b} = seed!(c, [{0, 3500, 10}, {1, 3500, 5}])
    %{2 => s} = stored!(c, [{2, 3500, 20}])

    assert Persistence.merge_items(owner, a, s, 3500) == :ok
    assert storage(c) == [{6, 2, 3500, 30}]

    assert Persistence.move_item_lot(owner, %{b | lot: 5}, %{s | lot: 30}, 3500, 2) == :ok
    assert cells(c) == [{9, 1, 3500, 3}]
    assert storage(c) == [{6, 2, 3500, 32}]

    assert {:ok, key} = Persistence.split_item(owner, %{s | lot: 32}, {9, 9}, 3500, 12)
    assert cells(c) == [{9, 1, 3500, 3}, {9, 9, 3500, 12}]
    assert storage(c) == [{6, 2, 3500, 20}]
    assert %{9 => %{key: ^key}} = held(c)

    assert {:ok, key6} = Persistence.split_item(owner, %{b | lot: 3}, {6, 8}, 3500, 1)
    assert storage_rows(c) == [{2, nil}, {8, nil}]
    assert %{8 => %{key: ^key6}} = stored!(c, [])

    assert Enum.map(log_rows(), & &1.type) == ["item_merged", "item_lot_moved", "item_split", "item_split"]

    assert [_, _, %{details: %{"from_key" => _, "box" => 9, "slot" => 9}}, %{details: %{"box" => 6, "slot" => 8}}] =
             log_rows()
  end

  # the final state of an auto-arrange: slots 0 to 5 hold A (3500 x10), B (3500 x10), C (250), D (251), E (252),
  # F (3500 x5); A merges into B (deleted, B 20), C, D and E rotate (slots 2 -> 3 -> 4 -> 2), F moves to slot 0 with
  # its lot changed to 7 and B keeps its slot with a lot change
  defp arrangement(c) do
    held =
      seed!(c, [{0, 3500, 10}, {1, 3500, 10}, {2, 250, 1}, {3, 251, 1}, {4, 252, 1}, {5, 3500, 5}])

    items = [
      Map.put(held[0], :to, :deleted),
      Map.put(held[1], :to, {1, 20}),
      Map.put(held[2], :to, {3, 1}),
      Map.put(held[3], :to, {4, 1}),
      Map.put(held[4], :to, {2, 1}),
      Map.put(held[5], :to, {0, 7})
    ]

    logs = [
      %{type: :item_merged, key: held[0].key, item_id: 3500, count: 10, into_key: held[1].key},
      %{type: :item_lot_moved, key: held[5].key, item_id: 3500, count: 2, into_key: held[1].key}
    ]

    {held, items, logs}
  end

  test "arrange_items/3 writes the final rows, parks nothing behind and writes the log rows", %{c: c, owner: owner} do
    {held, items, logs} = arrangement(c)
    # the keys of a map are not ordered: pass the items in reverse, the function sorts them
    assert Persistence.arrange_items(owner, Enum.reverse(items), logs) == :ok

    assert cells(c) == [{9, 0, 3500, 7}, {9, 1, 3500, 20}, {9, 2, 252, 1}, {9, 3, 250, 1}, {9, 4, 251, 1}]
    now = held(c)
    assert now[0].key == held[5].key
    assert now[1].key == held[1].key
    assert {now[2].key, now[3].key, now[4].key} == {held[4].key, held[2].key, held[3].key}
    assert repo().all(from(i in Persistence.ItemInstance, where: i.slot < 0 or i.box == 63)) == []

    assert Enum.map(log_rows(), &Map.take(&1, [:type, :item_key, :item_id, :count, :details])) == [
             %{
               type: "item_merged",
               item_key: held[0].key,
               item_id: 3500,
               count: 10,
               details: %{"into_key" => held[1].key}
             },
             %{
               type: "item_lot_moved",
               item_key: held[5].key,
               item_id: 3500,
               count: 2,
               details: %{"into_key" => held[1].key}
             }
           ]
  end

  test "arrange_items/3 with a stale held item is a mismatch and changes nothing", %{c: c, owner: owner} do
    {held, items, logs} = arrangement(c)
    before = cells(c)
    stale_items = List.update_at(items, 3, &stale/1)

    assert Persistence.arrange_items(owner, stale_items, logs) == {:error, :mismatch}
    assert cells(c) == before
    assert held(c)[3].key == held[3].key
    assert log_rows() == []
  end

  test "arrange_items/3 without logs writes no game log row", %{c: c, owner: owner} do
    %{0 => a, 1 => b} = seed!(c, [{0, 1250, 1}, {1, 250, 1}])
    assert Persistence.arrange_items(owner, [Map.put(a, :to, {1, 1}), Map.put(b, :to, {0, 1})], []) == :ok
    assert cells(c) == [{9, 0, 250, 1}, {9, 1, 1250, 1}]
    assert log_rows() == []
  end
end
