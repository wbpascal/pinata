defmodule GameData do
  @moduledoc """
  Client and server data tables, loaded once at start-up (ADR 0006).

  Text columns are raw bytes in the client's legacy code page. They are never converted to UTF-8 and are not valid
  UTF-8 in general; code that logs or compares such text converts at that point.

  This module is the only one that touches `persistent_term` (the keys are `{GameData, schema}` and `{GameData, :client_checksums}`).
  """

  use Boundary,
    deps: [Clock, Random],
    exports: [
      Schema,
      SingleData,
      BadNameFilter,
      MapInfo,
      ItemInfo,
      ItemInfoServer,
      ItemServerEquipTypeInfo,
      ItemSort,
      BelongTypeInfo,
      ItemMoney,
      KQItem,
      UseClassTypeInfo,
      ItemUseEffect,
      ActiveSkill,
      HairInfo,
      HairColorInfo,
      FaceInfo,
      ActionViewInfo,
      CharDefault,
      CharDefaultItem,
      CharDefaultSkill,
      CharDefaultQuest,
      CharDefaultShortcut,
      TutorialDefaultItem,
      FieldList,
      ShineNpc,
      LinkTable,
      NpcItemList,
      ChrCommon,
      ClassParam,
      MobInfo,
      TownPortal,
      SpamerPenalty,
      SpamerPenaltyRule,
      BlockData,
      DataFile,
      ClientData
    ]

  require Logger

  @doc """
  SHA-256 (lower-case hex) of every file of the data directory: relative path, size and content, in path order.
  The default SQLite files `pinata.db*` at the top level are left out. Symlinked directories are not entered.
  """
  @spec digest(Path.t()) :: String.t()
  def digest(data_dir) do
    ctx =
      data_dir
      |> files("")
      |> Enum.reject(&String.starts_with?(&1, "pinata.db"))
      |> Enum.sort()
      |> Enum.reduce(:crypto.hash_init(:sha256), fn rel, ctx ->
        path = Path.join(data_dir, rel)
        ctx = :crypto.hash_update(ctx, [rel, 0, <<File.stat!(path).size::64>>])
        path |> File.stream!(1_048_576) |> Enum.reduce(ctx, &:crypto.hash_update(&2, &1))
      end)

    ctx |> :crypto.hash_final() |> Base.encode16(case: :lower)
  end

  # Relative paths of the regular files below dir/rel; the top-level filter of digest/1 matches the first segment.
  defp files(dir, rel) do
    dir
    |> Path.join(rel)
    |> File.ls!()
    |> Enum.flat_map(fn name ->
      child = Path.join(rel, name)
      path = Path.join(dir, child)

      cond do
        # not entered: a link loop would never end
        File.lstat!(path).type == :symlink and File.dir?(path) -> []
        File.dir?(path) -> files(dir, child)
        true -> [child]
      end
    end)
  end

  @doc """
  Loads the tables of `schemas` (and the tables they refer to) from `data_dir`. All problems come back together.

  With `strict_references: false` a dangling reference is a logged warning, not an error.
  """
  @spec load(Path.t(), [module()], strict_references: boolean()) :: :ok | {:error, [String.t(), ...]}
  def load(data_dir, schemas, opts) do
    if File.dir?(data_dir) do
      started = Clock.monotonic_time(:millisecond)

      with {:ok, tables, warnings} <- GameData.Loader.parse(data_dir, schemas, Keyword.fetch!(opts, :strict_references)) do
        store(tables, warnings, Clock.monotonic_time(:millisecond) - started)
      end
    else
      {:error,
       [
         "#{data_dir}: data directory not found. Create it from an original 9Data folder with the release command " <>
           "bin/pinata eval \"GameData.Release.import_data(~s(<9Data folder>), ~s(#{data_dir}))\" " <>
           "or, from a source checkout, with mix pinata.import_data <9Data folder> #{data_dir}"
       ]}
    end
  end

  defp store(tables, warnings, took) do
    Enum.each(warnings, &Logger.warning("GameData: #{&1}"))
    # A second load in the same VM (an application restart in tests) puts equal terms, which persistent_term ignores.
    Enum.each(tables, fn {schema, table} -> :persistent_term.put({GameData, schema}, table) end)
    log(tables, took)
  end

  defp log(tables, took) do
    rows = tables |> Map.values() |> Enum.map(&map_size(&1.rows)) |> Enum.sum()
    bytes = :erts_debug.flat_size(tables) * :erlang.system_info(:wordsize)
    Logger.info("GameData: #{map_size(tables)} tables, #{rows} rows, #{took} ms, #{bytes} bytes")
  end

  @doc "The number of rows of `schema`. Raises when the table was not loaded."
  @spec count(module()) :: non_neg_integer()
  def count(schema), do: map_size(table(schema).rows)

  @doc "The row of `schema` with this key. Raises when the table was not loaded (the part forgot to declare it)."
  @spec fetch(module(), term()) :: {:ok, struct()} | :error
  def fetch(schema, key), do: Map.fetch(table(schema).rows, key)

  @doc "The rows of `schema` whose indexed `field` equals `value`, in file order. Raises when the table was not loaded."
  @spec lookup(module(), atom(), term()) :: [struct()]
  def lookup(schema, field, value), do: table(schema).indexes |> Map.fetch!(field) |> Map.get(value, [])

  @doc "Every row of `schema`, in key order. Raises when the table was not loaded."
  @spec all(module()) :: [struct()]
  def all(schema), do: for({_key, row} <- Enum.sort(table(schema).rows), do: row)

  @doc """
  The row that `field` of `row` refers to, by key or by an indexed field (the later row wins). `:error` when it
  dangles (possible with `data.strict_references = false`) and for the empty cell (`nil`) of a folder table.
  """
  @spec follow(struct(), atom()) :: {:ok, struct()} | :error
  def follow(%schema{} = row, field) do
    value = Map.fetch!(row, field)

    case Keyword.fetch!(schema.__schema__().references, field) do
      {target, target_field} -> GameData.Loader.resolve(table(target), {:field, target_field}, value)
      target -> GameData.Loader.resolve(table(target), :key, value)
    end
  end

  @doc """
  The item with this ID: its `ItemInfo` row and its `ItemInfoServer` row. `:error` when either is missing: an item
  without a server row is an unknown item to every handler. Raises when the tables were not loaded.
  """
  @spec item(integer()) :: {:ok, {GameData.ItemInfo.t(), GameData.ItemInfoServer.t()}} | :error
  def item(id) do
    with {:ok, info} <- fetch(GameData.ItemInfo, id),
         {:ok, server} <- follow(info, :id),
         do: {:ok, {info, server}}
  end

  @doc """
  The `ItemSortOrder` of an item: the 0-based position of the first `ItemSort` row whose `ItemSort_Index` is the
  one of its `ItemInfoServer` row (byte for byte). `:error` without such a row (possible only with
  `data.strict_references = false`). Raises when the table was not loaded.
  """
  @spec item_sort_order(GameData.ItemInfoServer.t()) :: {:ok, non_neg_integer()} | :error
  def item_sort_order(%GameData.ItemInfoServer{item_sort: name}) do
    rows = table(GameData.ItemSort).rows

    case for({n, %GameData.ItemSort{index: ^name}} <- rows, do: n) do
      [] -> :error
      numbers -> {:ok, Enum.min(numbers) - 1}
    end
  end

  @doc "Every schema module, in the order of `docs/technical/tables.md`. A new schema module gets a line here."
  @spec schemas() :: [module()]
  def schemas do
    [
      GameData.SingleData,
      GameData.BadNameFilter,
      GameData.MapInfo,
      GameData.ItemInfo,
      GameData.ItemInfoServer,
      GameData.ItemServerEquipTypeInfo,
      GameData.ItemSort,
      GameData.BelongTypeInfo,
      GameData.ItemMoney,
      GameData.KQItem,
      GameData.UseClassTypeInfo,
      GameData.ItemUseEffect,
      GameData.ActiveSkill,
      GameData.HairInfo,
      GameData.HairColorInfo,
      GameData.FaceInfo,
      GameData.ActionViewInfo,
      GameData.CharDefault,
      GameData.CharDefaultItem,
      GameData.CharDefaultSkill,
      GameData.CharDefaultQuest,
      GameData.CharDefaultShortcut,
      GameData.TutorialDefaultItem,
      GameData.FieldList,
      GameData.ShineNpc,
      GameData.LinkTable,
      GameData.NpcItemList,
      GameData.ChrCommon,
      GameData.ClassParam,
      GameData.MobInfo,
      GameData.TownPortal,
      GameData.SpamerPenalty,
      GameData.SpamerPenaltyRule
    ]
  end

  @doc "The plain field maps: the `FieldList` rows with `KQ = 0` and no sub-map range, in file order. Raises when the table was not loaded."
  @spec plain_field_maps() :: [GameData.FieldList.t()]
  def plain_field_maps do
    for {_row, %{kq: 0, sub_from: "-", sub_to: "-"} = field} <- Enum.sort(table(GameData.FieldList).rows), do: field
  end

  @doc "Hashes the 49 tables of the Client data check (`GameData.ClientData`) and keeps the result for `client_checksums/0`."
  @spec load_client_checksums(Path.t()) :: :ok | {:error, [String.t(), ...]}
  def load_client_checksums(data_dir) do
    started = Clock.monotonic_time(:millisecond)

    with {:ok, checksums} <- GameData.ClientData.checksums(data_dir) do
      :persistent_term.put({GameData, :client_checksums}, checksums)
      took = Clock.monotonic_time(:millisecond) - started
      Logger.info("GameData: Client data check: #{length(checksums)} tables hashed, #{took} ms")
    end
  end

  @doc "The checksums of the Client data check. Raises when they were not loaded (the node runs no Zone part)."
  @spec client_checksums() :: [GameData.ClientData.checksum()]
  def client_checksums, do: :persistent_term.get({GameData, :client_checksums})

  defp table(schema), do: :persistent_term.get({GameData, schema})
end
