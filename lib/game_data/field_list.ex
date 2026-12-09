defmodule GameData.FieldList do
  @moduledoc """
  Schema of table `FieldList` of `World/Field.txt` (server data table): one row per map or sub-map range. The map name repeats (`Rou`), so the key is the row. `sub_from` / `sub_to` are `"-"` for a map without sub-map range. `chat` / `shout`: 1 = allowed on the map (Z02 §3). `machine` is the original's zone (machine) number of the map, the column named by `ServerInfo/_ServerGroup.txt` (shipped `Fiesta`): a map change between two maps of one machine number is a `0x1809` (Z01 §7.1). `can_item` / `can_stone`: 1 = items / soul stones may be used on the map (Z04 §13.2); `can_item` 0 refuses item use (`0x3016 {0x710}`, `Zone.ItemUse`).
  """

  @behaviour GameData.Schema

  @enforce_keys [
    :map_id_client,
    :sub_from,
    :sub_to,
    :serial,
    :map_name,
    :kq,
    :chat,
    :shout,
    :machine,
    :can_item,
    :can_stone
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          map_id_client: binary(),
          sub_from: binary(),
          sub_to: binary(),
          serial: integer(),
          map_name: binary(),
          kq: integer(),
          chat: integer(),
          shout: integer(),
          machine: integer(),
          can_item: integer(),
          can_stone: integer()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:csv, "tables/World/Field/FieldList.csv"},
      key: :row,
      columns: [
        map_id_client: {"MapIDClient", :string},
        sub_from: {"SubFrom", :string},
        sub_to: {"SubTo", :string},
        serial: {"Serial", :integer},
        map_name: {"MapName", :string},
        kq: {"KQ", :integer},
        chat: {"Chat", :integer},
        shout: {"Shout", :integer},
        # shortcut: the column name is the shipped "Fiesta", read _ServerGroup.txt when a data set uses another name
        machine: {"Fiesta", :integer},
        can_item: {"CanItem", :integer},
        can_stone: {"CanStone", :integer}
      ],
      indexes: [:map_id_client],
      references: []
    }
  end
end
