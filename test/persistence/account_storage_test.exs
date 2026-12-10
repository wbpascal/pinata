defmodule Persistence.AccountStorageTest do
  # The account storage operations of Persistence (load_account_storage/2, move_storage_cen/3) and their game log
  # rows. Tests of the inside of the boundary: they may call `Persistence.Repo.active/0`.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.GameLog

  setup do
    :ok = TestSessions.empty_accounts()
    repo().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("storer", "pw")
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_794_733_600_925_868)
    on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)

    c = Factory.character(uid, %{name: "Storer", money: 500})
    %{c: c, uid: uid, owner: %{world_id: c.world_id, account_id: uid, character_id: c.id}}
  end

  defp repo, do: Persistence.Repo.active()

  defp log_rows do
    repo().all(
      from(g in GameLog,
        order_by: g.id,
        select: %{
          type: g.type,
          account_id: g.account_id,
          character_id: g.character_id,
          cen_delta: g.cen_delta,
          cen_after: g.cen_after,
          details: g.details
        }
      )
    )
  end

  test "load_account_storage/2 without a row: cen 0 and no instances", %{uid: uid} do
    assert Persistence.load_account_storage(0, uid) == {:ok, %{cen: 0, instances: []}}
    assert repo().all(from(s in Persistence.AccountStorage, select: s.cen)) == []
  end

  test "load_account_storage/2 reads the cen and the instances of box 6 in slot order, of one world only", %{uid: uid} do
    :ok = Factory.put_storage_cen(uid, 1000)
    :ok = Factory.put_storage_cen(uid, 77, 5)

    for {world, slot, item_id} <- [{0, 5, 3500}, {0, 1, 750}, {5, 0, 3500}] do
      Factory.item_instance(%{
        owner: {:account, uid},
        world_id: world,
        box: 6,
        slot: slot,
        item_id: item_id,
        lot: 1,
        attr: nil
      })
    end

    assert {:ok, %{cen: 1000, instances: [first, second]}} = Persistence.load_account_storage(0, uid)
    assert {first.box, first.slot, first.item_id, first.lot} == {6, 1, 750, 1}
    assert {second.box, second.slot, second.item_id} == {6, 5, 3500}
    assert Map.keys(first) |> Enum.sort() == [:attributes, :box, :expires_at, :item_id, :key, :lot, :slot, :upgrade]

    assert {:ok, %{cen: 77, instances: [other]}} = Persistence.load_account_storage(5, uid)
    assert {other.slot, other.item_id} == {0, 3500}
    assert log_rows() == []
  end

  test "move_storage_cen/3 deposits: both balances, one storage_cen_deposited row; the first deposit creates the row",
       %{c: c, owner: owner} do
    assert Persistence.move_storage_cen(owner, :deposit, %{amount: 200, cen: 500, storage_cen: 0}) == :ok
    assert Factory.cen(c.id) == 300
    assert Factory.storage_cen(c.account_id) == 200

    assert [
             %{
               type: "storage_cen_deposited",
               account_id: account_id,
               character_id: character_id,
               cen_delta: -200,
               cen_after: 300,
               details: %{"storage_cen_after" => 200}
             }
           ] = log_rows()

    assert {account_id, character_id} == {c.account_id, c.id}

    assert Persistence.move_storage_cen(owner, :deposit, %{amount: 300, cen: 300, storage_cen: 200}) == :ok
    assert {Factory.cen(c.id), Factory.storage_cen(c.account_id)} == {0, 500}
  end

  test "move_storage_cen/3 withdraws: both balances, one storage_cen_withdrawn row", %{c: c, uid: uid, owner: owner} do
    :ok = Factory.put_storage_cen(uid, 1000)
    assert Persistence.move_storage_cen(owner, :withdraw, %{amount: 400, cen: 500, storage_cen: 1000}) == :ok
    assert Factory.cen(c.id) == 900
    assert Factory.storage_cen(uid) == 600

    assert [
             %{
               type: "storage_cen_withdrawn",
               cen_delta: 400,
               cen_after: 900,
               details: %{"storage_cen_after" => 600}
             }
           ] = log_rows()
  end

  test "a wrong expected character cen or storage cen is a mismatch and changes nothing",
       %{c: c, uid: uid, owner: owner} do
    :ok = Factory.put_storage_cen(uid, 1000)

    for direction <- [:deposit, :withdraw] do
      assert Persistence.move_storage_cen(owner, direction, %{amount: 10, cen: 499, storage_cen: 1000}) ==
               {:error, :mismatch}

      assert Persistence.move_storage_cen(owner, direction, %{amount: 10, cen: 500, storage_cen: 999}) ==
               {:error, :mismatch}
    end

    assert {Factory.cen(c.id), Factory.storage_cen(uid)} == {500, 1000}
    assert log_rows() == []
  end

  test "a mismatch of the first deposit leaves no row behind", %{c: c, uid: uid, owner: owner} do
    assert Persistence.move_storage_cen(owner, :deposit, %{amount: 10, cen: 499, storage_cen: 0}) ==
             {:error, :mismatch}

    assert Persistence.load_account_storage(c.world_id, uid) == {:ok, %{cen: 0, instances: []}}
    assert repo().all(from(s in Persistence.AccountStorage, select: s.cen)) == []
  end

  test "move_storage_cen/3 does not change the stored cen of the character when the log cannot be written",
       %{c: c, owner: owner} do
    repo().query!("ALTER TABLE game_log RENAME TO game_log_off")
    on_exit(fn -> repo().query!("ALTER TABLE game_log_off RENAME TO game_log") end)

    assert Persistence.move_storage_cen(owner, :deposit, %{amount: 10, cen: 500, storage_cen: 0}) ==
             {:error, :database}

    assert {Factory.cen(c.id), Factory.storage_cen(c.account_id)} == {500, 0}
  end
end
