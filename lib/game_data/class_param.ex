defmodule GameData.ClassParam do
  @moduledoc """
  Schema of table `Param` of the 27 files `World/Param<Class>Server.txt` (server data tables, struct
  `PrimaryParameter`): the class level table, one file per character class with one row per level (1 to 150). The
  files are read in class order (`CharClassManager` @ FUN_00449aa0, Z12 §2.1; `CharClass::cc_Load` @ FUN_0044a3d0,
  Z12 §3.4): 1 Fighter, 2 CleverFighter, 3 Warrior, 4 Gladiator, 5 Knight, 6 Cleric, 7 HighCleric, 8 Paladin,
  9 HolyKnight, 10 Guardian, 11 Archer, 12 HawkArcher, 13 Scout, 14 SharpShooter, 15 Ranger, 16 Mage, 17 WizMage,
  18 Enchanter, 19 Warrock, 20 Wizard, 21 Joker, 22 Chaser, 23 Cruel, 24 Closer, 25 Assassin, 26 Sentinel,
  27 Savior. This version reads the soul stone columns: `soul_hp` / `soul_sp` is the heal of one HP / SP soul stone,
  `max_soul_hp` / `max_soul_sp` the number of stones a character may hold, `price_hp_stone` / `price_sp_stone` the
  price of one stone in cen. The stat columns are not read until milestone 4. Verified against the captures
  (`hp.recover`, `hp.maxnum`, `hp.price`, `sp.recover`, `sp.maxnum`, `sp.price` of `0x3C05`): Cleric level 33 =
  443, 100, 55, 590, 114, 37; Fighter level 40 = 784, 170, 80, 439, 84, 42; Fighter level 1 = 36, 15, 3, 8, 7, 1.
  """

  @behaviour GameData.Schema

  @classes ~w(Fighter CleverFighter Warrior Gladiator Knight Cleric HighCleric Paladin HolyKnight Guardian Archer
              HawkArcher Scout SharpShooter Ranger Mage WizMage Enchanter Warrock Wizard Joker Chaser Cruel Closer
              Assassin Sentinel Savior)

  @files Enum.map(@classes, &"Param#{&1}Server")

  @enforce_keys [
    :file,
    :table,
    :level,
    :soul_hp,
    :max_soul_hp,
    :price_hp_stone,
    :soul_sp,
    :max_soul_sp,
    :price_sp_stone
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          file: binary(),
          table: binary(),
          level: integer(),
          soul_hp: integer(),
          max_soul_hp: integer(),
          price_hp_stone: integer(),
          soul_sp: integer(),
          max_soul_sp: integer(),
          price_sp_stone: integer()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      files: @files,
      source: {:csv_folder, "tables/World"},
      key: :level,
      columns: [
        level: {"Level", :integer},
        soul_hp: {"SoulHP", :integer},
        max_soul_hp: {"MAXSoulHP", :integer},
        price_hp_stone: {"PriceHPStone", :integer},
        soul_sp: {"SoulSP", :integer},
        max_soul_sp: {"MAXSoulSP", :integer},
        price_sp_stone: {"PriceSPStone", :integer}
      ],
      indexes: [],
      references: []
    }
  end

  @doc "The row of class number `class` (1 to 27) and `level`. `:error` for another class or a level without a row."
  @spec fetch(integer(), integer()) :: {:ok, t()} | :error
  def fetch(class, level) when is_integer(class) and class >= 1 and class <= length(@files) do
    file = Enum.at(@files, class - 1)

    case GameData.fetch(__MODULE__, {file, "", level}) do
      {:ok, %__MODULE__{} = row} -> {:ok, row}
      :error -> :error
    end
  end

  def fetch(_class, _level), do: :error
end
