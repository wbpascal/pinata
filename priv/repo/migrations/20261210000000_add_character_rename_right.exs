defmodule Persistence.Repo.Migrations.AddCharacterRenameRight do
  use Ecto.Migration

  def change do
    alter table(:characters) do
      # the rename right: a rename item sets it, the rename on the character list clears it
      add :rename_right, :boolean, null: false, default: false
      # set with the right by the premium item (F_ChangeRelation); nothing reads it yet (docs/roadmap.md)
      add :rename_resets_relations, :boolean, null: false, default: false
    end
  end
end
