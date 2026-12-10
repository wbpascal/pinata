defmodule GameData.ItemSort do
  @moduledoc """
  Schema of `ItemSort.shn` (server data table, 59 rows): the item groups in the order the auto-arrange sorts them
  (`Zone.Arrange`, issue 189). The 0-based row position is the original's `ItemSortOrder` (Z27 §3.4, §6.5); read it
  through `GameData.item_sort_order/1`. `ItemInfoServer.ItemSort_Index` refers to a row by name. Z27-B2 (the original
  cuts the row count to 8 bits) is not copied: 59 rows, no effect.
  """

  @behaviour GameData.Schema

  @enforce_keys [:index]
  defstruct @enforce_keys

  @type t :: %__MODULE__{index: binary()}

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ItemSort.shn"},
      key: :row,
      columns: [index: {"ItemSort_Index", :string}],
      indexes: [:index],
      references: []
    }
  end
end
