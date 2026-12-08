defmodule GameData.UseClassTypeInfo do
  @moduledoc """
  Schema of `UseClassTypeInfo.shn` (server data table): which character classes may use an item, by its
  `ItemInfo.use_class` (Z24 §7.1, Z27 §6.1). One column per class, 1 = allowed; class ID n (1 to 27) is the n-th
  class column. Read it with `allows?/2`.
  """

  @behaviour GameData.Schema

  @classes [
    :fig,
    :cfig,
    :war,
    :gla,
    :kni,
    :cle,
    :hcle,
    :pal,
    :hol,
    :gua,
    :arc,
    :harc,
    :sco,
    :sha,
    :ran,
    :mag,
    :wmag,
    :enc,
    :warl,
    :wiz,
    :jok,
    :chs,
    :cru,
    :cls,
    :ass,
    :sen,
    :sav
  ]

  @enforce_keys [:use_class | @classes]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          use_class: integer(),
          fig: integer(),
          cfig: integer(),
          war: integer(),
          gla: integer(),
          kni: integer(),
          cle: integer(),
          hcle: integer(),
          pal: integer(),
          hol: integer(),
          gua: integer(),
          arc: integer(),
          harc: integer(),
          sco: integer(),
          sha: integer(),
          ran: integer(),
          mag: integer(),
          wmag: integer(),
          enc: integer(),
          warl: integer(),
          wiz: integer(),
          jok: integer(),
          chs: integer(),
          cru: integer(),
          cls: integer(),
          ass: integer(),
          sen: integer(),
          sav: integer()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/UseClassTypeInfo.shn"},
      key: :use_class,
      columns: [
        use_class: {"UseClass", :integer},
        fig: {"Fig", :integer},
        cfig: {"Cfig", :integer},
        war: {"War", :integer},
        gla: {"Gla", :integer},
        kni: {"Kni", :integer},
        cle: {"Cle", :integer},
        hcle: {"Hcle", :integer},
        pal: {"Pal", :integer},
        hol: {"Hol", :integer},
        gua: {"Gua", :integer},
        arc: {"Arc", :integer},
        harc: {"Harc", :integer},
        sco: {"Sco", :integer},
        sha: {"Sha", :integer},
        ran: {"Ran", :integer},
        mag: {"Mag", :integer},
        wmag: {"Wmag", :integer},
        enc: {"Enc", :integer},
        warl: {"Warl", :integer},
        wiz: {"Wiz", :integer},
        jok: {"Jok", :integer},
        chs: {"Chs", :integer},
        cru: {"Cru", :integer},
        cls: {"Cls", :integer},
        ass: {"Ass", :integer},
        sen: {"Sen", :integer},
        sav: {"Sav", :integer}
      ],
      indexes: [],
      references: []
    }
  end

  @doc "Whether the character class with this ID (1 to 27) may use an item of this row. Any other ID: false."
  @spec allows?(t(), integer()) :: boolean()
  def allows?(%__MODULE__{} = row, class) when class in 1..27,
    do: Map.fetch!(row, Enum.at(@classes, class - 1)) == 1

  def allows?(%__MODULE__{}, _class), do: false
end
