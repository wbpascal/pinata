defmodule Factory do
  @moduledoc """
  Test-only inserts and reads of characters, items and cen (they have no public `Persistence` operation yet).

  Until the table `item_instances` exists (issue 183) an item instance is a row of `items` without its attribute
  bytes, and the account storage and its cen cannot be stored.
  """

  import Ecto.Query

  alias Persistence.Character
  alias Persistence.Item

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

  @doc "Inserts an equipped item (storage 8) of a character."
  @spec item(pos_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: Item.t()
  def item(character_id, slot, item_id, upgrade \\ 0) do
    Persistence.Repo.active().insert!(%Item{
      character_id: character_id,
      storage: 8,
      slot: slot,
      item_id: item_id,
      upgrade: upgrade
    })
  end

  @doc """
  Inserts an item instance from a seed (`Replay.Items.seed/0`). Until the table `item_instances` exists (issue 183)
  a character's instance becomes a row of `items` (`storage` = box, `slot`, `item_id`, `lot`) and the attribute bytes
  are not stored; an instance of the account storage (owner `{:account, id}`) cannot be stored and gives `:not_stored`.
  """
  @spec item_instance(Replay.Items.seed()) :: :stored | :not_stored
  def item_instance(%{owner: {:character, id}, box: box, slot: slot, item_id: item_id, lot: lot}) do
    _ =
      Persistence.Repo.active().insert!(%Item{
        character_id: id,
        storage: box,
        slot: slot,
        item_id: item_id,
        upgrade: 0,
        lot: lot
      })

    :stored
  end

  def item_instance(%{owner: {:account, _id}}), do: :not_stored

  @doc """
  The stored instances of an owner as `{box, slot, item_id, lot}`, in box and slot order (`[]` for an account until
  issue 183).
  """
  @spec item_instances(Replay.Items.owner()) :: [Replay.Items.cell()]
  def item_instances({:character, id}) do
    Persistence.Repo.active().all(
      from i in Item,
        where: i.character_id == ^id,
        order_by: [i.storage, i.slot],
        select: {i.storage, i.slot, i.item_id, i.lot}
    )
  end

  def item_instances({:account, _id}), do: []

  @doc "The cen of a character."
  @spec cen(pos_integer()) :: non_neg_integer()
  def cen(character_id), do: Persistence.Repo.active().get!(Character, character_id).money
end
