defmodule GameData.NpcItemList do
  @moduledoc """
  Schema of the folder `NPCItemList`: the shop list of each merchant. A file (one table) or a folder (one file per
  table) is named after the merchant's `MobName` in `ShineNPC`; `file` is that name, `table` the file name in the
  folder (`""` for a single file). The tabs of the shop window are the tables named `Tab` plus two digits, in ascending
  name order, or the one table of a single file; any other table name (the second `Tab08` of `HednisSkillGrunt`,
  `Tab08.2`) is loaded but not sold. Per tab the rows in ascending `Rec` order: row number `p` (from 0) and column `c`
  (0 to 5) give the slot `(p * 6 + c) band 0xFF` (`NPCItemList::ItemListOption::ilo_PacketMake` @ FUN_004c4de0); an
  empty cell (`-`) gets no good but counts its slot.

  A cell is an item's `InxName`. The columns are not references to `ItemInfo`: the 2016 data has four names with no
  item (`ManaBurn13`, `NorHpPotionProd`, `NorSpPotionProd`, `ActiveFeathers03_2`), and a declared reference would
  stop the start under `data.strict_references`. `Zone.Shop` resolves the names, leaves a name with no item out of the
  window and names it in a `warning` line at start-up.
  """

  @behaviour GameData.Schema

  @enforce_keys [:file, :table, :rec, :column00, :column01, :column02, :column03, :column04, :column05]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          file: binary(),
          table: binary(),
          rec: integer(),
          column00: binary() | nil,
          column01: binary() | nil,
          column02: binary() | nil,
          column03: binary() | nil,
          column04: binary() | nil,
          column05: binary() | nil
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:csv_folder, "tables/NPCItemList"},
      key: :rec,
      columns: [
        rec: {"Rec", :integer},
        column00: {"Column00", :string},
        column01: {"Column01", :string},
        column02: {"Column02", :string},
        column03: {"Column03", :string},
        column04: {"Column04", :string},
        column05: {"Column05", :string}
      ],
      indexes: [:file],
      references: []
    }
  end
end
