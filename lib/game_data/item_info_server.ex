defmodule GameData.ItemInfoServer do
  @moduledoc """
  Schema of `ItemInfoServer.shn` (server data table): the server half of an item row (Z27 §6.2). `GameData.ItemInfo`
  refers to it by `id`; an item without a row here is unknown to every handler (`GameData.item/1`). `vanish` and
  `looting` are times in milliseconds, `kq_item` marks an item of an instance (KQ). `iset_index` names the row of
  `GameData.ItemServerEquipTypeInfo` (the equipment slot of the item); it is not a reference. `item_sort` is the name
  of its `GameData.ItemSort` row (`ItemSort_Index`; the auto-arrange group, `GameData.item_sort_order/1`); a dangling
  name stops the start under `data.strict_references`, as the original's "Invalid ItemSort Index".
  """

  @behaviour GameData.Schema

  @enforce_keys [:id, :vanish, :looting, :kq_item, :iset_index, :item_sort]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: integer(),
          vanish: integer(),
          looting: integer(),
          kq_item: integer(),
          iset_index: integer(),
          item_sort: binary()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ItemInfoServer.shn"},
      key: :id,
      columns: [
        id: {"ID", :integer},
        vanish: {"Vanish", :integer},
        # lower case in the file
        looting: {"looting", :integer},
        kq_item: {"KQItem", :integer},
        iset_index: {"ISET_Index", :integer},
        item_sort: {"ItemSort_Index", :string}
      ],
      indexes: [],
      references: [item_sort: {GameData.ItemSort, :index}]
    }
  end
end
