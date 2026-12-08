defmodule Mix.Tasks.Pinata.TablesDoc do
  @shortdoc "Writes docs/technical/tables.md from the game data schema modules"
  @moduledoc """
  Writes `docs/technical/tables.md`. Run it after every change to a schema module in `lib/game_data/`;
  `mix check` fails while the file is stale.
  """

  use Boundary, classify_to: GameData
  use Mix.Task

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(_args) do
    Mix.Task.run("app.config")
    File.write!("docs/technical/tables.md", GameData.TablesDoc.render())
  end
end
