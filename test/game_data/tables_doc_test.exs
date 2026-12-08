defmodule GameData.TablesDocTest do
  use ExUnit.Case, async: true

  defmodule Fixture do
    @behaviour GameData.Schema
    defstruct [:file, :table, :rec, :item]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv_folder, "tables/NPCItemList"},
        key: :rec,
        columns: [rec: {"Rec", :integer}, item: {"Column00", :string}],
        indexes: [:file],
        references: [item: {GameData.ItemInfo, :inx_name}]
      }
    end
  end

  defmodule FilesFixture do
    @behaviour GameData.Schema
    defstruct [:file, :table, :rec]

    @impl GameData.Schema
    def __schema__ do
      %{
        files: ["One"],
        source: {:csv_folder, "tables/World"},
        key: :rec,
        columns: [rec: {"Rec", :integer}],
        indexes: [],
        references: []
      }
    end
  end

  defp short(module), do: module |> Module.split() |> List.last()

  test "tables.md is current" do
    assert File.read!("docs/technical/tables.md") == GameData.TablesDoc.render(),
           "docs/technical/tables.md is out of date: run mix pinata.tables_doc"
  end

  test "every schema module is listed" do
    {:ok, modules} = :application.get_key(:pinata, :modules)
    schemas = for m <- modules, Code.ensure_loaded?(m), function_exported?(m, :__schema__, 0), do: m
    assert Enum.sort(schemas) == Enum.sort(GameData.schemas())
  end

  test "every schema has a purpose" do
    for schema <- GameData.schemas() do
      assert {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(schema)
      assert String.trim(doc) != "", "#{inspect(schema)} has an empty moduledoc"
    end
  end

  test "a folder schema and a reference by name are rendered" do
    text = GameData.TablesDoc.render([Fixture])
    assert text =~ "## Fixture"
    assert text =~ "folder of CSV files"
    assert text =~ "Key: `{file, table, rec}`"
    assert text =~ "`ItemInfo.inx_name` (by name, the later row wins)"
  end

  test "a folder schema with files names how many it reads" do
    text = GameData.TablesDoc.render([FilesFixture])
    assert text =~ "Source: `tables/World` (folder of CSV files, only the 1 file the module names)."
  end

  test "the user page has a line per table" do
    page = File.read!("docs/user/game-data.md")

    for schema <- GameData.schemas() do
      {_format, path} = schema.__schema__().source
      assert page =~ "`#{path}`", "docs/user/game-data.md has no line for #{path}"

      assert page =~ "tables.md##{String.downcase(short(schema))}",
             "docs/user/game-data.md does not link #{short(schema)}"
    end
  end
end
