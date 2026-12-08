defmodule Persistence.ItemOperation do
  @moduledoc """
  Private to `Persistence`: runs the statements of one item operation inside the caller's `repo.transact`
  (ADR 0015, ADR 0004). Every public item operation of `Persistence` builds its statements and its game log rows
  and calls `run/4`; nothing else writes `item_instances`.

  Statement kinds:

  - `{:cen, %{world_id, character_id, expected, new}}`: sets the cen of a character from the expected balance;
    a deleted character is a mismatch.
  - `{:create, new}`: inserts an instance into a free cell; with a `:key` it inserts it again under that key
    (pick-up, buy-back). The database issues every other key.
  - `{:delete, expected}`: deletes the instance with the expected key, owner, box, slot and lot.
  - `{:change, expected, changes}`: changes the instance with the expected key, owner, box, slot and lot; a change
    of owner, box or slot needs a free target cell.

  Rules: every `:cen` stands before every instance statement, with strictly ascending `character_id`; the keys of
  the instance statements ascend in the order of their first appearance (a key may appear again later: the
  exchange parks the lower key, moves the higher one, then moves the lower one). Statements run in the given order.
  A broken rule raises `ArgumentError`. An affected-row count other than 1 (or an occupied cell) stops the run with
  `{:error, :mismatch}`; the caller leaves its transaction with it, which rolls back. After the last statement the
  log callback gets the keys of the `:create` statements (in statement order) and returns the game log rows,
  written in the same transaction. `expires_at` is written in whole seconds (a time from `Clock` is cut to the
  second).
  """

  import Ecto.Query

  alias Persistence.Character
  alias Persistence.GameLog
  alias Persistence.ItemInstance

  @type owner :: %{world_id: non_neg_integer(), account_id: pos_integer(), character_id: pos_integer() | nil}

  @type expected :: %{
          key: pos_integer(),
          world_id: non_neg_integer(),
          account_id: pos_integer(),
          character_id: pos_integer() | nil,
          box: 0..63,
          slot: integer(),
          lot: pos_integer()
        }

  @type new :: %{
          optional(:key) => pos_integer(),
          world_id: non_neg_integer(),
          account_id: pos_integer(),
          character_id: pos_integer() | nil,
          box: 0..63,
          slot: integer(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          upgrade: 0..255,
          expires_at: DateTime.t() | nil,
          attributes: %{optional(String.t()) => term()}
        }

  @type changes :: %{
          optional(:character_id) => pos_integer() | nil,
          optional(:box) => 0..63,
          optional(:slot) => integer(),
          optional(:lot) => pos_integer(),
          optional(:upgrade) => 0..255,
          optional(:expires_at) => DateTime.t() | nil,
          optional(:attributes) => map()
        }

  @type cen :: %{
          world_id: non_neg_integer(),
          character_id: pos_integer(),
          expected: non_neg_integer(),
          new: non_neg_integer()
        }

  @type statement :: {:cen, cen()} | {:create, new()} | {:delete, expected()} | {:change, expected(), changes()}

  @type log :: {GameLog.type(), GameLog.fields()}

  @doc """
  Runs the statements in order inside the caller's transaction, then writes the game log rows that `log` returns
  for the created keys. Returns the created keys in statement order.
  """
  @spec run(Persistence.Repo.t(), DateTime.t(), [statement()], ([pos_integer()] -> [log()])) ::
          {:ok, [pos_integer()]} | {:error, :mismatch | :database}
  def run(repo, %DateTime{} = now, statements, log) when is_list(statements) and is_function(log, 1) do
    unless repo.in_transaction?(), do: raise(ArgumentError, "ItemOperation.run/4 runs inside the caller's transaction")
    check_order!(statements)

    with {:ok, keys} <- run_statements(repo, statements, []),
         :ok <- write_log(repo, now, log.(keys)) do
      {:ok, keys}
    end
  end

  defp check_order!(statements) do
    {cens, items} = Enum.split_while(statements, &match?({:cen, _cen}, &1))

    if Enum.any?(items, &match?({:cen, _cen}, &1)),
      do: raise(ArgumentError, "a :cen statement stands after an instance statement")

    ids = Enum.map(cens, fn {:cen, cen} -> cen.character_id end)
    unless ascending?(ids), do: raise(ArgumentError, "the :cen statements are not in ascending character order")

    keys = items |> Enum.flat_map(&key/1) |> Enum.uniq()
    unless ascending?(keys), do: raise(ArgumentError, "the instance keys do not ascend in order of appearance")
  end

  defp key({:create, %{key: key}}), do: [key]
  defp key({:create, _new}), do: []
  defp key({:delete, expected}), do: [expected.key]
  defp key({:change, expected, _changes}), do: [expected.key]

  defp ascending?(list), do: list |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> a < b end)

  defp run_statements(_repo, [], created), do: {:ok, Enum.reverse(created)}

  defp run_statements(repo, [statement | rest], created) do
    case run_statement(repo, statement) do
      :ok -> run_statements(repo, rest, created)
      {:created, key} -> run_statements(repo, rest, [key | created])
      {:error, :mismatch} -> {:error, :mismatch}
    end
  end

  defp run_statement(repo, {:cen, cen}) do
    query =
      from(c in Character.live(),
        where: c.id == ^cen.character_id and c.world_id == ^cen.world_id and c.money == ^cen.expected
      )

    one(repo.update_all(query, set: [money: cen.new]))
  end

  defp run_statement(repo, {:delete, expected}) do
    one(repo.delete_all(from(i in ItemInstance, where: ^guard(expected))))
  end

  defp run_statement(repo, {:change, expected, changes}) do
    moves? = Enum.any?([:character_id, :box, :slot], &Map.has_key?(changes, &1))
    target = Map.merge(expected, Map.take(changes, [:character_id, :box, :slot]))

    if moves? and repo.exists?(cell(target)) do
      {:error, :mismatch}
    else
      set = changes |> whole_seconds() |> Map.to_list()
      one(repo.update_all(from(i in ItemInstance, where: ^guard(expected)), set: set))
    end
  end

  defp run_statement(repo, {:create, new}) do
    taken? =
      repo.exists?(cell(new)) or
        (Map.has_key?(new, :key) and repo.exists?(from(i in ItemInstance, where: i.id == ^new.key)))

    row = new |> Map.take([:world_id, :account_id, :character_id, :box, :slot, :item_id, :lot, :upgrade]) |> keyed(new)
    row = Map.merge(row, whole_seconds(%{expires_at: new.expires_at, attributes: new.attributes}))

    with false <- taken?,
         {1, [%{id: key}]} <- repo.insert_all(ItemInstance, [row], returning: [:id]) do
      {:created, key}
    else
      _other -> {:error, :mismatch}
    end
  end

  # `expires_at` in whole seconds: a time from `Clock` carries microseconds, the column and the wire do not.
  defp whole_seconds(%{expires_at: %DateTime{} = t} = fields), do: %{fields | expires_at: DateTime.truncate(t, :second)}
  defp whole_seconds(fields), do: fields

  defp keyed(row, %{key: key}), do: Map.put(row, :id, key)
  defp keyed(row, _new), do: row

  defp one({1, _}), do: :ok
  defp one({_count, _}), do: {:error, :mismatch}

  defp guard(expected) do
    dynamic(
      [i],
      i.id == ^expected.key and i.world_id == ^expected.world_id and i.account_id == ^expected.account_id and
        i.box == ^expected.box and i.slot == ^expected.slot and i.lot == ^expected.lot and
        ^owner_guard(expected.character_id)
    )
  end

  defp owner_guard(nil), do: dynamic([i], is_nil(i.character_id))
  defp owner_guard(character_id), do: dynamic([i], i.character_id == ^character_id)

  # The cell of an instance: box and slot of a character, or the slot of the account storage of a world.
  defp cell(%{character_id: nil} = c) do
    from(i in ItemInstance,
      where:
        i.world_id == ^c.world_id and i.account_id == ^c.account_id and is_nil(i.character_id) and i.slot == ^c.slot
    )
  end

  defp cell(c),
    do: from(i in ItemInstance, where: i.character_id == ^c.character_id and i.box == ^c.box and i.slot == ^c.slot)

  defp write_log(_repo, _now, []), do: :ok

  defp write_log(repo, now, [{type, fields} | rest]) do
    with :ok <- GameLog.write(repo, type, now, fields), do: write_log(repo, now, rest)
  end
end
