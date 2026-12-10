defmodule GameData.KQItem do
  @moduledoc """
  Schema of `KQItem.shn` (server data table): one row per kingdom quest item with a pick-up limit. `pickup_limit` is
  the largest lot of the item that a character may hold in its inventory after a pick-up, 0 means no limit
  (`KQItemDataBox::kqidb_CanPickUp`, Z16 §2.6; `Zone.PickUp`, refusal `0x34A`). `item` names the `ItemInfo` row by
  `InxName`; the original exits on a row without an item. The columns `MoveSpdRate` and `AbsoluteAttack` are not read.
  The 2016 data has two rows (`KQ_InvincibleHammer`, `KQ_Ice01`, limit 1 each).
  """

  @behaviour GameData.Schema

  @enforce_keys [:item, :pickup_limit]
  defstruct @enforce_keys

  @type t :: %__MODULE__{item: binary(), pickup_limit: integer()}

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/KQItem.shn"},
      key: :item,
      columns: [item: {"ItemIndex", :string}, pickup_limit: {"PickupLimit", :integer}],
      indexes: [],
      references: [item: {GameData.ItemInfo, :inx_name}]
    }
  end
end
