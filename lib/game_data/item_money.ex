defmodule GameData.ItemMoney do
  @moduledoc """
  Schema of `ItemMoney.shn` (client data table, one of the 49 checked tables): one row per good that the original
  sells for other items. Only the good (`IM_ItemIDX`) is read; `IM_MoneyIDX` and `IM_MoneyLot` are not. Pinata sells
  for cen only and refuses these goods (issue 165, point 5; `Zone.Shop.price/1`). The column is not declared as a
  reference to `ItemInfo`, so that a name with no item cannot stop the start.
  """

  @behaviour GameData.Schema

  @enforce_keys [:item]
  defstruct @enforce_keys

  @type t :: %__MODULE__{item: binary()}

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ItemMoney.shn"},
      key: :item,
      columns: [item: {"IM_ItemIDX", :string}],
      indexes: [],
      references: []
    }
  end
end
