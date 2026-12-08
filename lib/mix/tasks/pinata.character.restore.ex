defmodule Mix.Tasks.Pinata.Character.Restore do
  @shortdoc "Restores a deleted character"
  @moduledoc """
  Restores a deleted character by its id; refused when its slot or its name is taken by another character. Usage:
  `mix pinata.character.restore <character id>`. See `docs/user/operation.md`, "Deleted characters".
  """

  use Boundary, classify_to: Persistence
  use Mix.Task

  @usage "Usage: mix pinata.character.restore <character id>"

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(args) do
    with [id] <- args,
         {id, ""} <- Integer.parse(id) do
      Mix.Task.run("app.config")

      try do
        Persistence.Release.restore_character(id)
      rescue
        error in RuntimeError -> Mix.raise(error.message)
      end
    else
      _ -> Mix.raise(@usage)
    end
  end
end
