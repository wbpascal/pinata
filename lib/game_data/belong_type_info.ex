defmodule GameData.BelongTypeInfo do
  @moduledoc """
  Schema of `BelongTypeInfo.shn` (server data table): what may be done with an item, by its `ItemInfo.bt_inx`
  (Z04 §1.3, Z27 §6.1). Every flag is 1 (yes) or 0 (no): bound to the character when put on, no drop, no sale, no
  storage, no trade, no deletion.
  """

  @behaviour GameData.Schema

  @enforce_keys [:bt_inx, :put_on_belonged, :no_drop, :no_sell, :no_storage, :no_trade, :no_delete]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          bt_inx: integer(),
          put_on_belonged: integer(),
          no_drop: integer(),
          no_sell: integer(),
          no_storage: integer(),
          no_trade: integer(),
          no_delete: integer()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/BelongTypeInfo.shn"},
      key: :bt_inx,
      columns: [
        bt_inx: {"BT_Inx", :integer},
        put_on_belonged: {"PutOnBelonged", :integer},
        no_drop: {"NoDrop", :integer},
        no_sell: {"NoSell", :integer},
        no_storage: {"NoStorage", :integer},
        no_trade: {"NoTrade", :integer},
        no_delete: {"NoDelete", :integer}
      ],
      indexes: [],
      references: []
    }
  end
end
