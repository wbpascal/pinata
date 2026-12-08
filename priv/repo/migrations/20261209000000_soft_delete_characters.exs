defmodule Persistence.Repo.Migrations.SoftDeleteCharacters do
  use Ecto.Migration

  # A deleted character keeps its row (deleted_at set); slot and name are unique among the live ones only.
  def change do
    alter table(:characters) do
      # nil: the character is not deleted
      add :deleted_at, :utc_datetime
    end

    drop unique_index(:characters, [:world_id, :account_id, :slot])
    drop unique_index(:characters, [:world_id, :name_key])
    create unique_index(:characters, [:world_id, :account_id, :slot], where: "deleted_at IS NULL")
    create unique_index(:characters, [:world_id, :name_key], where: "deleted_at IS NULL")
  end
end
