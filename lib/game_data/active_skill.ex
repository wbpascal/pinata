defmodule GameData.ActiveSkill do
  @moduledoc """
  Schema of `ActiveSkill.shn` (client data table, one of the 49 of the Client data check): the active skills. This
  version reads only `InxName`, `CastTime` and `DlyTime` (milliseconds): the use skill of an item
  (`ItemInfo.ItemUseSkill`, for a potion `UsePotion`: cast time 0, delay 3,000 ms) gives the cooldown of item use
  (`Zone.ItemUse`).

  `ID` and `InxName` each repeat once in the 2016 data, so the key is the row; a look-up by name
  (`GameData.lookup/3` on `:inx_name`) takes the last row, the rule of a reference by name.
  """

  @behaviour GameData.Schema

  @enforce_keys [:inx_name, :cast_time, :dly_time]
  defstruct @enforce_keys

  @type t :: %__MODULE__{inx_name: binary(), cast_time: integer(), dly_time: integer()}

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ActiveSkill.shn"},
      key: :row,
      columns: [
        inx_name: {"InxName", :string},
        cast_time: {"CastTime", :integer},
        dly_time: {"DlyTime", :integer}
      ],
      indexes: [:inx_name],
      references: []
    }
  end
end
