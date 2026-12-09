defmodule Persistence.ItemsTest do
  # Tests of the inside of the boundary: they may call `Persistence.Repo.active/0`.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.ItemInstance

  @columns ~w(id world_id account_id character_id box slot item_id lot upgrade expires_at attributes)a

  setup do
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    {:ok, id} = Persistence.create_account("admin", "pw")
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_794_733_600_925_868)
    on_exit(fn -> Application.delete_env(:pinata, :clock_source) end)

    c = Factory.character(id, %{slot: 0, name: "A"})
    owner = %{world_id: c.world_id, account_id: id, character_id: c.id}

    stored =
      repo.insert!(%ItemInstance{
        world_id: c.world_id,
        account_id: id,
        character_id: c.id,
        box: 9,
        slot: 4,
        item_id: 250,
        lot: 3,
        upgrade: 5,
        expires_at: DateTime.from_unix!(1_800_000_000),
        attributes: %{"licences" => [1, 2]}
      })

    instance = %{
      key: stored.id,
      box: 9,
      slot: 4,
      item_id: 250,
      lot: 3,
      upgrade: 5,
      expires_at: DateTime.from_unix!(1_800_000_000),
      attributes: %{"licences" => [1, 2]}
    }

    %{owner: owner, instance: instance, c: c}
  end

  defp repo, do: Persistence.Repo.active()

  defp rows(c),
    do: repo().all(from(i in ItemInstance, where: i.character_id == ^c.id)) |> Enum.map(&Map.take(&1, @columns))

  test "drop_item/3 deletes the row", %{owner: owner, instance: instance, c: c} do
    assert :ok = Persistence.drop_item(owner, instance, "RouN")
    assert rows(c) == []
  end

  test "drop_item/3 with a wrong lot, slot or owner is a mismatch and deletes nothing", ctx do
    %{owner: owner, instance: instance, c: c} = ctx
    before = rows(c)
    assert {:error, :mismatch} = Persistence.drop_item(owner, %{instance | lot: 2}, "RouN")
    assert {:error, :mismatch} = Persistence.drop_item(owner, %{instance | slot: 5}, "RouN")
    assert {:error, :mismatch} = Persistence.drop_item(%{owner | character_id: c.id + 1}, instance, "RouN")
    assert {:error, :mismatch} = Persistence.drop_item(%{owner | account_id: owner.account_id + 1}, instance, "RouN")
    assert rows(c) == before
  end

  test "return_dropped_item/3 after a drop restores an equal row under the same key", ctx do
    %{owner: owner, instance: instance, c: c} = ctx
    before = rows(c)
    assert :ok = Persistence.drop_item(owner, instance, "RouN")
    assert :ok = Persistence.return_dropped_item(owner, instance, "RouN")
    assert rows(c) == before
  end

  test "return_dropped_item/3 into an occupied cell is a mismatch", %{owner: owner, instance: instance, c: c} do
    before = rows(c)
    assert :ok = Persistence.drop_item(owner, instance, "RouN")

    Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: 4, item_id: 0, lot: 1, attr: nil})
    assert {:error, :mismatch} = Persistence.return_dropped_item(owner, instance, "RouN")
    refute rows(c) == before
    assert [%{item_id: 0}] = rows(c)
  end

  test "destroy_item/3 deletes the row; a wrong lot is a mismatch", %{owner: owner, instance: instance, c: c} do
    assert {:error, :mismatch} = Persistence.destroy_item(owner, %{instance | lot: 1}, "RouN")
    assert [_] = rows(c)
    assert :ok = Persistence.destroy_item(owner, instance, "RouN")
    assert rows(c) == []
  end
end
