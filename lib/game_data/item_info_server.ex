defmodule GameData.ItemInfoServer do
  @moduledoc """
  Schema of `ItemInfoServer.shn` (server data table): the server half of an item row (Z27 §6.2). `GameData.ItemInfo`
  refers to it by `id`; an item without a row here is unknown to every handler (`GameData.item/1`). `vanish` and
  `looting` are times in milliseconds, `kq_item` marks an item of an instance (KQ).
  """

  @behaviour GameData.Schema

  @enforce_keys [:id, :vanish, :looting, :kq_item]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: integer(),
          vanish: integer(),
          looting: integer(),
          kq_item: integer()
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
        kq_item: {"KQItem", :integer}
      ],
      indexes: [],
      references: []
    }
  end
end
