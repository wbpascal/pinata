defmodule Persistence.Repo.Migrations.CreateItemInstances do
  use Ecto.Migration

  # ADR 0015: an item instance is a row with a database-issued key (`id`) that is never reused. SQLite gets
  # `INTEGER PRIMARY KEY AUTOINCREMENT` for a :bigserial key; a PostgreSQL sequence never reuses a value.
  # `character_id` is null exactly for the account storage (box 6).
  @checks [
    world_id: "world_id BETWEEN 0 AND 255",
    character_id: "(character_id IS NULL) = (box = 6)",
    box: "box BETWEEN 0 AND 63",
    slot: "slot BETWEEN -1 AND 1023",
    item_id: "item_id BETWEEN 0 AND 65535",
    lot: "lot >= 1",
    upgrade: "upgrade BETWEEN 0 AND 255"
  ]

  def up do
    create table(:item_instances, primary_key: [name: :id, type: :bigserial]) do
      add :world_id, :integer, null: false, check: check(:world_id)
      add :account_id, references(:accounts, on_delete: :delete_all), null: false

      add :character_id, references(:characters, on_delete: :delete_all),
        null: true,
        check: check(:character_id)

      add :box, :integer, null: false, check: check(:box)
      add :slot, :integer, null: false, check: check(:slot)
      add :item_id, :integer, null: false, check: check(:item_id)
      add :lot, :integer, null: false, default: 1, check: check(:lot)
      add :upgrade, :integer, null: false, default: 0, check: check(:upgrade)
      add :expires_at, :utc_datetime
      add :attributes, :map, null: false, default: %{}
    end

    constraints()

    create unique_index(:item_instances, [:character_id, :box, :slot])
    create unique_index(:item_instances, [:world_id, :account_id, :slot], where: "character_id IS NULL")

    # Every row of `items` becomes an instance with its key, in the order of character, box and slot.
    execute("""
    INSERT INTO item_instances (world_id, account_id, character_id, box, slot, item_id, lot, upgrade)
    SELECT c.world_id, c.account_id, i.character_id, i.storage, i.slot, i.item_id, i.lot, i.upgrade
    FROM items i JOIN characters c ON c.id = i.character_id
    ORDER BY i.character_id, i.storage, i.slot
    """)

    drop table(:items)
  end

  def down, do: raise(Ecto.MigrationError, "the copy of items into item_instances cannot be reversed")

  # SQLite takes a check only as a column option, PostgreSQL ignores that option and takes a separate constraint.
  defp check(column), do: %{name: name(column), expr: Keyword.fetch!(@checks, column)}

  defp name(column), do: "item_instances_#{column}_check"

  defp constraints do
    if repo().__adapter__() == Ecto.Adapters.Postgres do
      for {column, expr} <- @checks, do: create(constraint(:item_instances, name(column), check: expr))
    end
  end
end
