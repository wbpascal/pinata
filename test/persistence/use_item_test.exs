defmodule Persistence.UseItemTest do
  # Persistence.use_item/1: one piece less of an inventory instance, guarded by key, owner, slot and lot.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.GameLog
  alias Persistence.ItemInstance

  setup do
    :ok = TestSessions.empty_accounts()
    repo().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("useitem", "pw")
    c = Factory.character(uid, %{name: "User1"})
    other = Factory.character(uid, %{slot: 1, name: "User2"})
    :stored = Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: 2, item_id: 3500, lot: 13, attr: nil})
    key = repo().one!(from(i in ItemInstance, where: i.character_id == ^c.id, select: i.id))

    used = %{
      world_id: 0,
      account_id: uid,
      character_id: c.id,
      key: key,
      slot: 2,
      item_id: 3500,
      lot: 13,
      map: "RouN"
    }

    %{c: c, other: other, key: key, used: used}
  end

  defp repo, do: Persistence.Repo.active()
  defp keys(c), do: repo().all(from(i in ItemInstance, where: i.character_id == ^c.id, select: {i.id, i.lot}))
  defp log_rows, do: repo().aggregate(GameLog, :count)

  test "lot 13 becomes 12; the key stays", %{c: c, key: key, used: used} do
    assert :ok = Persistence.use_item(used)
    assert keys(c) == [{key, 12}]
    assert Factory.item_instances({:character, c.id}) == [{9, 2, 3500, 12}]
  end

  test "the last piece deletes the row", %{c: c, used: used} do
    repo().update_all(ItemInstance, set: [lot: 1])
    assert :ok = Persistence.use_item(%{used | lot: 1})
    assert keys(c) == []
  end

  test "a wrong lot, slot or character is a mismatch; nothing changes", %{c: c, other: other, key: key, used: used} do
    for wrong <- [%{used | lot: 12}, %{used | slot: 3}, %{used | character_id: other.id}, %{used | lot: 1}] do
      assert {:error, :mismatch} = Persistence.use_item(wrong)
    end

    assert keys(c) == [{key, 13}]
    assert log_rows() == 0
  end
end
