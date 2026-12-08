defmodule Persistence.ItemOperationTest do
  # Tests of the inside of the boundary: they may call `Persistence.Repo.active/0`.
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Persistence.Character
  alias Persistence.GameLog
  alias Persistence.ItemInstance
  alias Persistence.ItemOperation

  @now DateTime.from_unix!(1_794_733_600)

  setup do
    repo = Persistence.Repo.active()
    repo.query!("DELETE FROM accounts")
    repo.query!("DELETE FROM game_log")
    {:ok, id} = Persistence.create_account("admin", "pw")
    Application.put_env(:pinata, :clock_source, TestClock)
    TestClock.set(1_794_733_600_925_868)

    on_exit(fn ->
      Application.delete_env(:pinata, :clock_source)
      Application.put_env(:pinata, :game_log_enabled, true)
    end)

    a = Factory.character(id, %{slot: 0, name: "A", money: 100})
    b = Factory.character(id, %{slot: 1, name: "B", money: 50})
    %{id: id, a: a, b: b}
  end

  defp repo, do: Persistence.Repo.active()

  defp run(statements, log \\ fn _keys -> [] end),
    do: repo().transact(fn -> ItemOperation.run(repo(), @now, statements, log) end)

  defp new(c, box, slot, attrs \\ %{}) do
    Map.merge(
      %{
        world_id: c.world_id,
        account_id: c.account_id,
        character_id: c.id,
        box: box,
        slot: slot,
        item_id: 3001,
        lot: 1,
        upgrade: 0,
        expires_at: nil,
        attributes: %{}
      },
      attrs
    )
  end

  defp create(c, box, slot, attrs \\ %{}) do
    assert {:ok, [key]} = run([{:create, new(c, box, slot, attrs)}])
    key
  end

  defp expected(key) do
    i = repo().get!(ItemInstance, key)

    %{key: key, world_id: i.world_id, account_id: i.account_id, character_id: i.character_id, box: i.box}
    |> Map.merge(%{slot: i.slot, lot: i.lot})
  end

  defp snapshot do
    {repo().all(from(i in ItemInstance, order_by: i.id)), repo().all(from(c in Character, order_by: c.id)),
     repo().aggregate(GameLog, :count)}
  end

  test "a created row keeps every column", %{a: a} do
    attrs = %{
      item_id: 13_503,
      lot: 3,
      upgrade: 9,
      expires_at: ~U[2027-01-02 03:04:00Z],
      attributes: %{"option_flag" => 1, "options" => [[1, 5], [4, 5]], "user_title" => "4865726f"}
    }

    key = create(a, 9, 4, attrs)

    assert %ItemInstance{
             id: ^key,
             world_id: 0,
             character_id: character_id,
             box: 9,
             slot: 4,
             item_id: 13_503,
             lot: 3,
             upgrade: 9,
             expires_at: ~U[2027-01-02 03:04:00Z],
             attributes: %{"option_flag" => 1, "options" => [[1, 5], [4, 5]], "user_title" => "4865726f"}
           } = repo().get!(ItemInstance, key)

    assert character_id == a.id
  end

  test "expires_at is written in whole seconds and round-trips through the factory", %{a: a} do
    key = create(a, 9, 4, %{item_id: 13_503, expires_at: ~U[2027-01-02 03:04:00.925868Z]})
    assert repo().get!(ItemInstance, key).expires_at == ~U[2027-01-02 03:04:00Z]

    assert {:ok, []} = run([{:change, expected(key), %{expires_at: ~U[2027-01-03 05:06:00.500000Z]}}])
    assert repo().get!(ItemInstance, key).expires_at == ~U[2027-01-03 05:06:00Z]

    bytes = Factory.item_attr({:character, a.id}, 9, 4)
    seed = %{owner: {:character, a.id}, box: 9, slot: 5, item_id: 13_503, lot: 1, attr: bytes}
    assert Factory.item_instance(seed) == :stored
    assert repo().one!(from(i in ItemInstance, where: i.slot == 5)).expires_at == ~U[2027-01-03 05:06:00Z]
    assert Factory.item_attr({:character, a.id}, 9, 5) == bytes
  end

  test "the key of a deleted highest instance is not issued again; a re-insert keeps its key", %{a: a} do
    low = create(a, 9, 0)
    high = create(a, 9, 1)
    assert {:ok, []} = run([{:delete, expected(high)}])
    next = create(a, 9, 1)
    assert next > high

    assert {:ok, []} = run([{:delete, expected(low)}])
    assert {:ok, [^low]} = run([{:create, Map.put(new(a, 9, 5), :key, low)}])
    assert repo().get!(ItemInstance, low).slot == 5
    assert create(a, 9, 6) > next
  end

  test "each wrong expectation is a mismatch and changes nothing", %{id: id, a: a, b: b} do
    key = create(a, 9, 0, %{lot: 5})
    good = expected(key)
    before = snapshot()

    wrong = [
      %{good | key: key + 1},
      %{good | character_id: b.id},
      %{good | account_id: id + 1},
      %{good | world_id: 1},
      %{good | box: 8},
      %{good | slot: 1},
      %{good | lot: 4}
    ]

    for e <- wrong do
      assert run([{:delete, e}]) == {:error, :mismatch}, inspect(e)
      assert run([{:change, e, %{lot: 6}}]) == {:error, :mismatch}, inspect(e)
      assert snapshot() == before
    end

    cen = %{world_id: 0, character_id: a.id, expected: 99, new: 0}
    assert run([{:cen, cen}]) == {:error, :mismatch}
    assert run([{:cen, %{cen | expected: 100, world_id: 1}}]) == {:error, :mismatch}
    assert snapshot() == before

    assert {:ok, []} = run([{:cen, %{cen | expected: 100, new: 70}}, {:change, good, %{lot: 6}}])
    assert Factory.cen(a.id) == 70
    assert repo().get!(ItemInstance, key).lot == 6
  end

  test "a :cen statement on a deleted character is a mismatch", %{id: id, a: a} do
    assert :ok = Persistence.delete_character(0, id, a.slot)
    before = snapshot()

    assert run([{:cen, %{world_id: 0, character_id: a.id, expected: 100, new: 70}}]) == {:error, :mismatch}
    assert snapshot() == before
    assert Factory.cen(a.id) == 100
  end

  test "an occupied cell and an existing key are a mismatch", %{a: a, b: b} do
    first = create(a, 9, 0)
    second = create(a, 9, 1)
    before = snapshot()

    assert run([{:create, new(a, 9, 0)}]) == {:error, :mismatch}
    assert run([{:create, Map.put(new(a, 9, 7), :key, first)}]) == {:error, :mismatch}
    assert run([{:change, expected(second), %{slot: 0}}]) == {:error, :mismatch}
    assert snapshot() == before

    # another box and another character are other cells
    assert {:ok, [_key]} = run([{:create, new(a, 8, 0)}])
    assert {:ok, [_key]} = run([{:create, new(b, 9, 0)}])
  end

  test "a failing statement after a successful one leaves nothing of the first", %{a: a} do
    key = create(a, 9, 0)
    before = snapshot()

    assert run([
             {:cen, %{world_id: 0, character_id: a.id, expected: 100, new: 0}},
             {:create, new(a, 9, 1)},
             {:create, new(a, 9, 0)}
           ]) == {:error, :mismatch}

    assert snapshot() == before
    assert {:ok, []} = run([{:delete, expected(key)}])
  end

  test "an account-storage instance moves to a box of a character and back", %{id: id, a: a} do
    storage = %{new(a, 6, 0) | character_id: nil}
    assert {:ok, [key]} = run([{:create, storage}])
    assert %{character_id: nil, box: 6} = repo().get!(ItemInstance, key)

    # another account-storage instance in the same slot of the world is refused
    assert run([{:create, storage}]) == {:error, :mismatch}

    assert {:ok, []} = run([{:change, expected(key), %{character_id: a.id, box: 9, slot: 3}}])
    assert %{character_id: character_id, box: 9, slot: 3, account_id: ^id} = repo().get!(ItemInstance, key)
    assert character_id == a.id

    assert {:ok, []} = run([{:change, expected(key), %{character_id: nil, box: 6, slot: 0}}])
    assert %{character_id: nil, box: 6, slot: 0} = repo().get!(ItemInstance, key)
  end

  test "the exchange: park the lower key, move the higher one, move the lower one", %{a: a} do
    low = create(a, 9, 0, %{item_id: 1})
    high = create(a, 9, 1, %{item_id: 2})
    low_e = expected(low)

    assert {:ok, []} =
             run([
               {:change, low_e, %{slot: -1}},
               {:change, expected(high), %{slot: 0}},
               {:change, %{low_e | slot: -1}, %{slot: 1}}
             ])

    assert {repo().get!(ItemInstance, low).slot, repo().get!(ItemInstance, high).slot} == {1, 0}
  end

  test "the order rule", %{a: a, b: b} do
    low = create(a, 9, 0)
    high = create(a, 9, 1)
    cen = fn c -> {:cen, %{world_id: 0, character_id: c.id, expected: c.money, new: c.money}} end

    for statements <- [
          [{:delete, expected(high)}, {:delete, expected(low)}],
          [{:delete, expected(low)}, cen.(a)],
          [cen.(b), cen.(a)],
          [cen.(a), cen.(a)],
          [{:create, Map.put(new(a, 9, 5), :key, high + 10)}, {:delete, expected(low)}]
        ] do
      assert_raise ArgumentError, fn -> run(statements) end
    end

    assert {:ok, []} = run([cen.(a), cen.(b), {:delete, expected(low)}, {:delete, expected(high)}])
  end

  test "outside a transaction it raises", %{a: a} do
    assert_raise ArgumentError, fn -> ItemOperation.run(repo(), @now, [{:create, new(a, 9, 0)}], fn _ -> [] end) end
  end

  test "the log rows are written with the created keys; none with the log off", %{id: id, a: a} do
    log = fn keys ->
      for key <- keys,
          do: {:item_created, %{account_id: id, character_id: a.id, item_key: key, item_id: 3001, count: 1}}
    end

    assert {:ok, [k1, k2]} = run([{:create, new(a, 9, 0)}, {:create, new(a, 9, 1)}], log)
    rows = repo().all(from(g in GameLog, order_by: g.id, select: {g.type, g.item_key, g.logged_at}))
    assert rows == [{"item_created", k1, @now}, {"item_created", k2, @now}]

    Application.put_env(:pinata, :game_log_enabled, false)
    assert {:ok, [_key]} = run([{:create, new(a, 9, 2)}], log)
    assert repo().aggregate(GameLog, :count) == 2
  end
end
