defmodule GameData.Loader do
  @moduledoc """
  Parses and checks the tables of a data directory. Pure: no global storage, no logging (that is `GameData.load/3`).

  Every problem of every table is collected, so an administrator fixes them in one go.
  """

  # Keys: the key field's value, the row number for `key: :row`, `{file, table, k}` for a folder source.
  @type table :: %{rows: %{term() => struct()}, indexes: %{atom() => %{term() => [struct()]}}}

  @spec parse(Path.t(), [module()], boolean()) ::
          {:ok, %{module() => table()}, [String.t()]} | {:error, [String.t(), ...]}
  def parse(data_dir, schemas, strict_references?) do
    all = expand(schemas, [])
    results = Enum.map(all, fn schema -> {schema, build(data_dir, schema)} end)
    built = for {schema, {:ok, table}} <- results, into: %{}, do: {schema, table}
    problems = Enum.flat_map(results, fn {_schema, result} -> elem_problems(result) end)
    references = Enum.flat_map(all, &reference_problems(&1, built))
    {reference_errors, warnings} = if strict_references?, do: {references, []}, else: {[], references}

    case problems ++ reference_errors do
      [] -> {:ok, built, warnings}
      all_problems -> {:error, all_problems}
    end
  end

  @doc "The row of `table` that a reference value names: by key, or by an indexed field (the last row wins)."
  @spec resolve(table(), :key | {:field, atom()}, term()) :: {:ok, struct()} | :error
  def resolve(_table, _by, nil), do: :error
  def resolve(table, :key, value), do: Map.fetch(table.rows, value)

  def resolve(table, {:field, field}, value) do
    case table.indexes |> Map.fetch!(field) |> Map.get(value, []) do
      [] -> :error
      rows -> {:ok, List.last(rows)}
    end
  end

  defp elem_problems({:error, problems}), do: problems
  defp elem_problems({:ok, _table}), do: []

  defp expand([], seen), do: Enum.reverse(seen)

  defp expand([schema | rest], seen) do
    if schema in seen do
      expand(rest, seen)
    else
      targets = Enum.map(schema.__schema__().references, fn {_field, reference} -> target(reference) end)
      expand(rest ++ targets, [schema | seen])
    end
  end

  defp target({target, _field}), do: target
  defp target(target), do: target

  defp build(data_dir, schema) do
    spec = schema.__schema__()

    case spec.source do
      {:csv_folder, rel} -> build_folder(data_dir, schema, spec, rel)
      {format, rel} -> build_file(data_dir, schema, spec, format, rel)
    end
  end

  defp build_file(data_dir, schema, spec, format, rel) do
    with {:ok, rows} <- file_rows(GameData.DataFile.path(data_dir, rel), format, schema, spec, rel, nil) do
      {:ok, assemble(spec, rows)}
    end
  end

  defp build_folder(data_dir, schema, spec, rel) do
    case Map.fetch(spec, :files) do
      {:ok, names} ->
        files =
          for name <- names do
            file_rel = rel <> "/" <> name <> ".csv"
            {GameData.DataFile.path(data_dir, file_rel), file_rel, name, ""}
          end

        build_files(schema, spec, files)

      :error ->
        case folder_files(GameData.DataFile.path(data_dir, rel), rel) do
          {:error, problems} -> {:error, problems}
          {:ok, []} -> {:error, ["#{rel}: no CSV file in the folder"]}
          {:ok, files} -> build_files(schema, spec, files)
        end
    end
  end

  defp build_files(schema, spec, files) do
    results =
      Enum.map(files, fn {path, file_rel, file, table} ->
        file_rows(path, :csv, schema, spec, file_rel, {file, table})
      end)

    case Enum.flat_map(results, &elem_problems/1) do
      [] -> {:ok, assemble(spec, Enum.flat_map(results, fn {:ok, rows} -> rows end))}
      problems -> {:error, problems}
    end
  end

  # -> {:ok, [{path, rel of the file, file, table}]} in load order, or {:error, problems}.
  # File.ls and Path.join, not Path.wildcard: the data directory path may hold wildcard characters.
  defp folder_files(dir, rel) do
    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.sort()
        |> Enum.map(&folder_entry(dir, rel, &1))
        |> Enum.reduce({[], []}, fn
          {:ok, files}, {all, problems} -> {[files | all], problems}
          {:error, problem}, {all, problems} -> {all, [problem | problems]}
        end)
        |> case do
          {all, []} -> all |> Enum.reverse() |> Enum.concat() |> unique_tables()
          {_all, problems} -> {:error, Enum.reverse(problems)}
        end

      {:error, reason} when reason in [:enoent, :enotdir] ->
        {:error, ["#{rel}: folder not found"]}

      {:error, reason} ->
        {:error, ["#{rel}: #{:file.format_error(reason)}"]}
    end
  end

  defp folder_entry(dir, rel, name) do
    path = Path.join(dir, name)
    entry_rel = rel <> "/" <> name

    cond do
      File.dir?(path) -> sub_folder(path, entry_rel, name)
      csv?(name) and File.regular?(path) -> {:ok, [{path, entry_rel, Path.rootname(name), ""}]}
      true -> {:ok, []}
    end
  end

  defp sub_folder(path, entry_rel, name) do
    case File.ls(path) do
      {:ok, inner} ->
        files =
          for table <- Enum.sort(inner),
              csv?(table),
              table_path = Path.join(path, table),
              File.regular?(table_path),
              do: {table_path, entry_rel <> "/" <> table, name, Path.rootname(table)}

        {:ok, files}

      {:error, reason} ->
        {:error, "#{entry_rel}: #{:file.format_error(reason)}"}
    end
  end

  # Two files with the same {file, table} (B.csv and B.CSV on a case-sensitive file system) would
  # give the same row keys, and the later would replace the earlier without a word.
  defp unique_tables(files) do
    {_seen, problems} =
      Enum.reduce(files, {%{}, []}, fn {_path, file_rel, file, table}, {seen, problems} ->
        case Map.fetch(seen, {file, table}) do
          {:ok, first_rel} -> {seen, ["#{file_rel}: same file and table as #{first_rel}" | problems]}
          :error -> {Map.put(seen, {file, table}, file_rel), problems}
        end
      end)

    case problems do
      [] -> {:ok, files}
      problems -> {:error, Enum.reverse(problems)}
    end
  end

  defp csv?(name), do: String.downcase(Path.extname(name), :ascii) == ".csv"

  # -> {:ok, [{key, row}]} in file order, or {:error, problems}. folder: nil or {file, table}.
  defp file_rows(path, format, schema, spec, rel, folder) do
    case File.read(path) do
      {:error, :enoent} -> {:error, ["#{rel}: file not found"]}
      {:error, reason} -> {:error, ["#{rel}: #{:file.format_error(reason)}"]}
      {:ok, binary} -> binary |> read(format) |> table(schema, spec, {rel, folder})
    end
  end

  defp assemble(spec, rows) do
    ordered = Enum.map(rows, fn {_key, row} -> row end)
    indexes = Map.new(spec.indexes, fn field -> {field, Enum.group_by(ordered, &Map.fetch!(&1, field))} end)
    %{rows: Map.new(rows), indexes: indexes}
  end

  defp read(binary, :shn) do
    with {:ok, columns, rows} <- GameData.Shn.decode(binary) do
      {:ok, Enum.map(columns, & &1.name), Enum.map(columns, & &1.kind), rows}
    end
  end

  defp read(binary, :csv) do
    with {:ok, header, rows} <- GameData.Csv.decode(binary), do: {:ok, header, nil, rows}
  end

  defp table({:error, message}, _schema, _spec, {rel, _folder}), do: {:error, ["#{rel}: #{message}"]}

  defp table({:ok, header, kinds, rows}, schema, spec, {rel, _folder} = source) do
    positions = header |> Enum.with_index() |> Map.new()
    {columns, problems} = resolve_columns(spec.columns, positions, kinds, rel)

    if problems == [] do
      build_rows(rows, schema, spec, columns, length(header), source)
    else
      {:error, problems}
    end
  end

  # -> {[{field, position, type}], problems}
  defp resolve_columns(columns, positions, kinds, rel) do
    {found, problems} =
      Enum.reduce(columns, {[], []}, fn {field, {name, type}}, {found, problems} ->
        case resolve_column(Map.fetch(positions, name), kinds, type) do
          {:ok, pos} -> {[{field, pos, type} | found], problems}
          {:error, text} -> {found, ["#{rel}: column #{inspect(name)}#{text}" | problems]}
        end
      end)

    {Enum.reverse(found), Enum.reverse(problems)}
  end

  defp resolve_column(:error, _kinds, _type), do: {:error, " is missing"}

  defp resolve_column({:ok, pos}, kinds, type) do
    case kind_problem(kinds && Enum.at(kinds, pos), type) do
      nil -> {:ok, pos}
      text -> {:error, ": " <> text}
    end
  end

  defp kind_problem(nil, _type), do: nil
  defp kind_problem(kind, {:enum, _mapping}), do: kind_problem(kind, :integer)
  defp kind_problem(kind, kind), do: nil
  defp kind_problem(:string, :integer), do: "expected an integer, the file has a string column"
  defp kind_problem(_kind, :integer), do: "expected an integer, the file has no integer column"
  defp kind_problem(_kind, :string), do: "expected a string, the file has a non-string column"

  defp build_rows(rows, schema, spec, columns, width, source) do
    {_n, _keyed, ordered, problems} =
      Enum.reduce(rows, {1, MapSet.new(), [], []}, fn row, {n, keyed, ordered, problems} ->
        {keyed, ordered, problems} =
          add_row(
            build_row(spec, row, columns, width, n, source),
            {schema, spec, n, source},
            {keyed, ordered, problems}
          )

        {n + 1, keyed, ordered, problems}
      end)

    if problems == [], do: {:ok, Enum.reverse(ordered)}, else: {:error, Enum.reverse(problems)}
  end

  defp add_row({:error, row_problems}, _context, {keyed, ordered, problems}),
    do: {keyed, ordered, Enum.reverse(row_problems, problems)}

  defp add_row({:ok, fields}, {schema, spec, n, {rel, folder}}, {keyed, ordered, problems}) do
    key = if spec.key == :row, do: n, else: Map.fetch!(fields, spec.key)

    if MapSet.member?(keyed, key) do
      {keyed, ordered, ["#{rel} row #{n}: duplicate key #{inspect(key)}" | problems]}
    else
      {full_key, fields} = with_folder(key, fields, folder)
      {MapSet.put(keyed, key), [{full_key, struct!(schema, fields)} | ordered], problems}
    end
  end

  defp with_folder(key, fields, nil), do: {key, fields}

  defp with_folder(key, fields, {file, table}),
    do: {{file, table, key}, fields |> Map.put(:file, file) |> Map.put(:table, table)}

  defp build_row(_spec, row, _columns, width, n, {rel, _folder}) when length(row) != width,
    do: {:error, ["#{rel} row #{n}: expected #{width} cells, got #{length(row)}"]}

  defp build_row(spec, row, columns, _width, n, {rel, folder}) do
    cells = List.to_tuple(row)
    names = spec.columns

    {fields, problems} =
      Enum.reduce(columns, {%{}, []}, fn {field, pos, type}, {fields, problems} ->
        case value(elem(cells, pos), type, folder != nil) do
          {:ok, value} ->
            {Map.put(fields, field, value), problems}

          {:error, text} ->
            {name, _type} = Keyword.fetch!(names, field)
            {fields, ["#{rel} row #{n}: column #{inspect(name)}: #{text}" | problems]}
        end
      end)

    if problems == [], do: {:ok, fields}, else: {:error, Enum.reverse(problems)}
  end

  defp value(cell, :integer, _folder?), do: integer(cell)

  defp value(cell, {:enum, mapping}, _folder?) do
    with {:ok, number} <- integer(cell) do
      case Map.fetch(mapping, number) do
        {:ok, atom} -> {:ok, atom}
        :error -> {:error, "#{number} is not a value of the enum"}
      end
    end
  end

  # In a folder source "-" is the empty cell.
  defp value("-", :string, true), do: {:ok, nil}

  # A copy, or each small string would keep the whole file binary alive in the stored table.
  defp value(cell, :string, _folder?), do: {:ok, :binary.copy(cell)}

  defp integer(cell) when is_integer(cell), do: {:ok, cell}

  defp integer(cell) do
    if Regex.match?(~r/\A-?[0-9]+\z/, cell),
      do: {:ok, String.to_integer(cell)},
      else: {:error, "expected an integer, got #{inspect(cell)}"}
  end

  defp reference_problems(schema, built) do
    case Map.fetch(built, schema) do
      {:ok, table} -> reference_problems(schema, schema.__schema__(), table, built)
      :error -> []
    end
  end

  defp reference_problems(schema, spec, table, built) do
    {_format, source} = spec.source

    for {field, reference} <- spec.references,
        {target, by} = by(schema, field, reference),
        {:ok, target_table} <- [Map.fetch(built, target)],
        {key, row} <- Enum.sort(table.rows),
        value = Map.fetch!(row, field),
        value != nil,
        resolve(target_table, by, value) == :error do
      {name, _type} = Keyword.fetch!(spec.columns, field)
      {_format, target_source} = target.__schema__().source

      "#{source} row key #{inspect(key)}: column #{inspect(name)} refers to #{inspect(value)}, " <>
        dangling_text(target, by, target_source)
    end
  end

  defp dangling_text(_target, :key, target_source), do: "which is not in #{target_source}"

  defp dangling_text(target, {:field, target_field}, target_source) do
    target_column =
      case Keyword.fetch(target.__schema__().columns, target_field) do
        {:ok, {column, _type}} -> column
        :error -> Atom.to_string(target_field)
      end

    "which is no #{inspect(target_column)} of #{target_source}"
  end

  defp by(schema, field, {target, target_field}) do
    if target_field in target.__schema__().indexes do
      {target, {:field, target_field}}
    else
      raise ArgumentError,
            "#{inspect(schema)}: the reference of #{inspect(field)} names #{inspect(target_field)} of " <>
              "#{inspect(target)}, which is not in the indexes of #{inspect(target)}"
    end
  end

  defp by(_schema, _field, target), do: {target, :key}
end
