defmodule GameData.Schema do
  @moduledoc """
  The behaviour of a schema module: one per data table that the server reads (ADR 0006).

  A schema lists only the columns the server reads. A column of the file that the schema does not list is ignored; a
  listed column that the file lacks is a structural mismatch.

  Column types: `:integer`, `:string`, and `{:enum, mapping}`, an integer column whose number the loader turns into
  the atom of `mapping`. A number outside the mapping is a structural mismatch that stops the start.

  References: `field: Target` names a row of `Target` by its key; `field: {Target, :target_field}` names it by the
  value of `target_field`, which must be one of the target's `indexes`. By name the comparison is byte for byte (so
  case-sensitive) and the last row of the target with that value wins. A `nil` value is not checked.

  Sources: `{:shn, path}` and `{:csv, path}` are one file. `{:csv_folder, path}` is a folder of CSV tables with the
  same columns: the `*.csv` files directly in the folder (`<file>.csv`, table `""`: the import writes a TXT file with
  one table as one CSV file) and one level down (`<file>/<table>.csv`). The struct of a folder schema has the two
  extra fields `:file` and `:table` (the names on disk), which are not in `columns` and may be in `indexes`. The row
  key is `{file, table, k}`, where `k` is the value of the `key` field, or the 1-based row number of that file for
  `key: :row`. Rows are in the order of the sorted folder entries, then as written. In a folder source a `:string`
  cell `-` is the empty cell and loads as `nil`. With `files` a `:csv_folder` source reads only `<path>/<name>.csv`
  for each name, in list order, each as file `name` and table `""`; a missing one is `<file>: file not found`.
  """

  @type column_type :: :integer | :string | {:enum, %{integer() => atom()}}

  @type target :: module() | {module(), atom()}

  @type t :: %{
          # only these files of a :csv_folder source (names without .csv), in this order
          optional(:files) => [String.t()],
          # path relative to the data directory
          source: {:shn | :csv | :csv_folder, String.t()},
          # a field name, or :row = the 1-based data row number (of the file, for a folder source)
          key: atom(),
          # field => {column name in the file, type}
          columns: [{atom(), {String.t(), column_type()}}],
          # fields with a non-unique index, rows kept in file order
          indexes: [atom()],
          # field => schema whose key the value must be, or {schema, indexed field} whose value it must be
          references: [{atom(), target()}]
        }

  @callback __schema__() :: t()
end
