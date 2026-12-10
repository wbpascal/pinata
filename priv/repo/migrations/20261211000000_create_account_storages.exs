defmodule Persistence.Repo.Migrations.CreateAccountStorages do
  use Ecto.Migration

  # The cen of the account storage: one row per world and account, created by the first deposit. The items of the
  # storage are rows of `item_instances` with box 6 and no character.
  @checks [
    world_id: "world_id BETWEEN 0 AND 255",
    cen: "cen >= 0"
  ]

  def up do
    create table(:account_storages, primary_key: false) do
      add :world_id, :integer, null: false, check: check(:world_id)
      add :account_id, references(:accounts, on_delete: :delete_all), null: false
      add :cen, :bigint, null: false, default: 0, check: check(:cen)
    end

    constraints()

    create unique_index(:account_storages, [:world_id, :account_id])
  end

  def down do
    drop table(:account_storages)
  end

  # SQLite takes a check only as a column option, PostgreSQL ignores that option and takes a separate constraint.
  defp check(column), do: %{name: name(column), expr: Keyword.fetch!(@checks, column)}

  defp name(column), do: "account_storages_#{column}_check"

  defp constraints do
    if repo().__adapter__() == Ecto.Adapters.Postgres do
      for {column, expr} <- @checks, do: create(constraint(:account_storages, name(column), check: expr))
    end
  end
end
