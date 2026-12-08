defmodule Persistence.Repo.Migrations.CreateGameLog do
  use Ecto.Migration

  # No foreign keys: a game log row outlives its character and its account (ADR 0014).
  def change do
    create table(:game_log) do
      add :logged_at, :utc_datetime, null: false
      add :type, :string, null: false
      add :account_id, :bigint
      add :character_id, :bigint
      add :actor_account_id, :bigint
      add :map, :string
      add :item_key, :bigint
      add :item_id, :integer
      add :count, :bigint
      add :cen_delta, :bigint
      add :cen_after, :bigint
      add :other_character_id, :bigint
      add :details, :map
    end

    create index(:game_log, [:character_id, :id])
    create index(:game_log, [:item_key, :id])
  end
end
