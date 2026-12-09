defmodule Factory do
  @moduledoc """
  Test-only inserts and reads of characters, item instances and cen (they have no public `Persistence` operation
  yet).

  An item instance is a row of `item_instances` with its stored attribute (`Proto.Packets.ItemAttr.to_stored/1`).
  An instance of the account storage (owner `{:account, id}`) is stored in world 0 unless the seed says
  `world_id`. The cen of the account storage is a row of `account_storages` (`put_storage_cen/3`, `storage_cen/2`).
  """

  import Ecto.Query

  alias Persistence.AccountStorage
  alias Persistence.Character
  alias Persistence.ItemInstance
  alias Proto.Packets.ItemAttr

  @defaults %{
    world_id: 0,
    slot: 0,
    name: "Char",
    level: 1,
    login_map: "RouN",
    race: 0,
    class: 1,
    gender: 0,
    hair: 0,
    hair_color: 0,
    face: 0,
    kq_map: "",
    kq_x: 0,
    kq_y: 0,
    kq_date: ~U[2026-01-01 00:00:00Z],
    tutorial_state: 2,
    tutorial_step: 0
  }

  # seconds from year 0 to the Unix epoch
  @epoch 62_167_219_200

  @doc "Inserts a character of the account; `attrs` override the defaults (`id` is allowed)."
  @spec character(pos_integer(), map()) :: Character.t()
  def character(account_id, attrs \\ %{}) do
    attrs = Map.merge(@defaults, attrs)
    attrs = Map.put_new(attrs, :name_key, String.downcase(attrs.name, :ascii))
    repo = Persistence.Repo.active()
    character = repo.insert!(struct!(Character, Map.put(attrs, :account_id, account_id)))

    # PostgreSQL does not advance the id sequence for an explicit id: a later real insert would collide.
    if repo.__adapter__() == Ecto.Adapters.Postgres do
      repo.query!("SELECT setval(pg_get_serial_sequence('characters', 'id'), (SELECT max(id) FROM characters))")
    end

    character
  end

  @doc "Inserts an equipped item (box 8) of a character, without attributes."
  @spec item(pos_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: ItemInstance.t()
  def item(character_id, slot, item_id, upgrade \\ 0) do
    repo = Persistence.Repo.active()
    character = repo.get!(Character, character_id)

    repo.insert!(%ItemInstance{
      world_id: character.world_id,
      account_id: character.account_id,
      character_id: character_id,
      box: 8,
      slot: slot,
      item_id: item_id,
      upgrade: upgrade
    })
  end

  @doc """
  Inserts an item instance from a seed (`Replay.Items.seed/0`): the seed's lot and the stored form of its attribute
  bytes (the class's default for `attr: nil`). A character's instance takes the character's world and account; an
  instance of the account storage is stored in the seed's `world_id` (default 0) without a character.

  `clock` converts the wire end time (server-local) to the stored UTC `expires_at`: the server's `Clock` by default;
  a replay setup passes `TestClock`, the clock of every replay (UTC+1, as the captures were recorded), so that the
  stored `expires_at` does not depend on the time zone of the host.
  """
  @spec item_instance(Replay.Items.seed(), module()) :: :stored
  def item_instance(
        %{owner: owner, box: box, slot: slot, item_id: item_id, lot: lot, attr: attr} = seed,
        clock \\ Clock
      ) do
    repo = Persistence.Repo.active()
    stored = stored(item_id, attr)

    owner =
      case owner do
        {:character, id} ->
          character = repo.get!(Character, id)
          %{world_id: character.world_id, account_id: character.account_id, character_id: id}

        {:account, id} ->
          %{world_id: Map.get(seed, :world_id, 0), account_id: id, character_id: nil}
      end

    _ =
      repo.insert!(
        struct!(
          ItemInstance,
          Map.merge(owner, %{
            box: box,
            slot: slot,
            item_id: item_id,
            lot: lot,
            upgrade: stored.upgrade,
            expires_at: expires_at(stored.end_time, clock),
            attributes: stored.attributes
          })
        )
      )

    :stored
  end

  defp stored(item_id, attr) do
    case {GameData.fetch(GameData.ItemInfo, item_id), attr} do
      {{:ok, %{class: class}}, nil} ->
        ItemAttr.to_stored(ItemAttr.default(class))

      {{:ok, %{class: class}}, attr} ->
        case ItemAttr.decode(class, attr) do
          {:ok, decoded} -> ItemAttr.to_stored(decoded)
          :error -> raise ArgumentError, "item #{item_id}: attribute #{Base.encode16(attr)} does not decode"
        end

      {:error, attr} when attr in [nil, ""] ->
        %{upgrade: 0, end_time: nil, attributes: %{}}

      {:error, attr} ->
        raise ArgumentError, "item #{item_id} has no ItemInfo row but the attribute #{Base.encode16(attr)}"
    end
  end

  # The inverse of `local_time/1` of the clock: the wire end time is server-local wall-clock time, `expires_at` is UTC.
  defp expires_at(nil, _clock), do: nil

  defp expires_at(%NaiveDateTime{} = local, clock) do
    g = :calendar.datetime_to_gregorian_seconds(NaiveDateTime.to_erl(local)) - @epoch
    offset = :calendar.datetime_to_gregorian_seconds(clock.local_time(g)) - @epoch - g
    DateTime.from_unix!(g - offset)
  end

  @doc """
  The stored instances of an owner as `{box, slot, item_id, lot}`, in box and slot order (an account: its rows
  without a character in world 0).
  """
  @spec item_instances(Replay.Items.owner()) :: [Replay.Items.cell()]
  def item_instances(owner) do
    Persistence.Repo.active().all(
      from i in owner_query(owner), order_by: [i.box, i.slot], select: {i.box, i.slot, i.item_id, i.lot}
    )
  end

  @doc """
  The wire attribute of the stored instance of an owner, box and slot (`Proto.Packets.ItemAttr.encode/1`); `clock`
  converts `expires_at` as in `item_instance/2`.
  """
  @spec item_attr(Replay.Items.owner(), non_neg_integer(), non_neg_integer(), module()) :: binary()
  def item_attr(owner, box, slot, clock \\ Clock) do
    row = Persistence.Repo.active().one!(from i in owner_query(owner), where: i.box == ^box and i.slot == ^slot)

    case GameData.fetch(GameData.ItemInfo, row.item_id) do
      {:ok, %{class: class}} ->
        end_time =
          if row.expires_at,
            do: NaiveDateTime.from_erl!(clock.local_time(DateTime.to_unix(row.expires_at))),
            else: nil

        stored = %{lot: row.lot, upgrade: row.upgrade, end_time: end_time, attributes: row.attributes}
        {:ok, attr} = ItemAttr.from_stored(class, stored)
        {:ok, bytes} = ItemAttr.encode(attr)
        bytes

      :error ->
        <<>>
    end
  end

  defp owner_query({:character, id}), do: from(i in ItemInstance, where: i.character_id == ^id)

  defp owner_query({:account, id}),
    do: from(i in ItemInstance, where: i.account_id == ^id and i.world_id == 0 and is_nil(i.character_id))

  @doc "Sets the cen of the account storage of an account (inserts the row, or replaces it)."
  @spec put_storage_cen(pos_integer(), non_neg_integer(), non_neg_integer()) :: :ok
  def put_storage_cen(account_id, cen, world_id \\ 0) do
    repo = Persistence.Repo.active()
    row = %{world_id: world_id, account_id: account_id, cen: cen}

    {1, _} =
      repo.insert_all(AccountStorage, [row],
        on_conflict: [set: [cen: cen]],
        conflict_target: [:world_id, :account_id]
      )

    :ok
  end

  @doc "The cen of the account storage of an account; 0 without a row."
  @spec storage_cen(pos_integer(), non_neg_integer()) :: non_neg_integer()
  def storage_cen(account_id, world_id \\ 0) do
    Persistence.Repo.active().one(
      from s in AccountStorage, where: s.world_id == ^world_id and s.account_id == ^account_id, select: s.cen
    ) || 0
  end

  @doc "The cen of a character."
  @spec cen(pos_integer()) :: non_neg_integer()
  def cen(character_id), do: Persistence.Repo.active().get!(Character, character_id).money
end
