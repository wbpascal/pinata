defmodule GameData.ItemInfo do
  @moduledoc """
  Schema of `ItemInfo.shn` (client data table): one row per item (Z27 §6.1). Target of the starting items of
  `GameData.CharDefaultItem` (D02 §3.3); read by character creation, the tutorial skip and by the equipment briefs of the Zone.

  `class`, `type`, `equip` and `item_func` are the complete enums of the original server (`ItemClassEnum`,
  `ItemTypeEnum`, `ItemEquipEnum`, `ItemFuncEnum`); any other number stops the start. `equip_slot/1` gives the slot
  number of an `equip` value back. The prices are `buy_price` and `sell_price` in cen, and `buy_fame`,
  `buy_g_token`, `buy_gb_coin` for goods priced in something else. `item_use_skill` is the `InxName` of the
  `GameData.ActiveSkill` row whose delay is the cooldown of using the item (`Zone.ItemUse`); it is not a reference,
  because `-` and names without a skill row occur. `grade_type` is the number of the original's `GradeType` (0 normal,
  1 named, 2 rare, 3 unique, 4 charge, 5 set, 6 legendary, 7 mythic), kept as a number so that a value outside the
  set cannot stop the start; the auto-arrange ranks it (`Zone.Arrange`).

  An item whose `ItemInfoServer` row is missing is unknown to every handler: read an item with `GameData.item/1`.
  A dangling `bt_inx` or `use_class` (possible only with `data.strict_references = false`) makes `GameData.follow/2`
  return `:error` and the handler refuses the action; there is no fallback to belong row 11. The original's check of
  file position and row count against `ItemInfoServer` (Z27 §3.2) is not copied. `inx_name` repeats 17 times in the
  2016 data; a reference by name takes the later row. `weapon_type` is the kind of weapon: 0 is none, 16 the
  invincible hammer; `Zone.Equip` compares it for the weapon skin rule.
  """

  @behaviour GameData.Schema

  @classes %{
    0 => :bytelot,
    1 => :wordlot,
    2 => :dwrdlot,
    3 => :questitem,
    4 => :amulet,
    5 => :weapon,
    6 => :armor,
    7 => :shield,
    8 => :boot,
    9 => :furniture,
    10 => :decoration,
    11 => :skillscroll,
    12 => :recallscroll,
    13 => :binditem,
    14 => :upsource,
    15 => :itemchest,
    16 => :wtlicence,
    17 => :kq,
    18 => :houseskin,
    19 => :upred,
    20 => :upblue,
    21 => :kqstep,
    22 => :feed,
    23 => :riding,
    24 => :amount,
    25 => :upgold,
    26 => :cosweapon,
    27 => :actionitem,
    28 => :gbcoin,
    29 => :capsule,
    30 => :closedcard,
    31 => :opencard,
    32 => :money,
    33 => :noeffect,
    34 => :enchant,
    35 => :activeskill,
    36 => :pup,
    37 => :cosshield,
    38 => :bracelet
  }

  @types %{0 => :equ, 1 => :exh, 2 => :etc, 3 => :quest, 4 => :startquest, 5 => :vip, 6 => :confirm}

  @equips %{
    0 => :none,
    1 => :hat,
    2 => :nouse03,
    3 => :nouse01,
    4 => :nouse02,
    5 => :facetattoo,
    6 => :necklace,
    7 => :body,
    8 => :bodyacc,
    9 => :back,
    10 => :lefthand,
    11 => :lefthandacc,
    12 => :righthand,
    13 => :righthandacc,
    14 => :bracelet,
    15 => :leftring,
    16 => :rightring,
    17 => :coseff,
    18 => :tail,
    19 => :leg,
    20 => :legacc,
    21 => :shoes,
    22 => :shoesacc,
    23 => :earring,
    24 => :mouth,
    25 => :minimon,
    26 => :eye,
    27 => :hatacc,
    28 => :minimon_r,
    29 => :shieldacc
  }

  @item_funcs %{
    0 => :none,
    1 => :endurekit_wc,
    2 => :endurekit_f,
    3 => :justrevival,
    4 => :change_name,
    5 => :change_relation,
    6 => :puton_clear
  }

  @enforce_keys [
    :id,
    :inx_name,
    :type,
    :class,
    :max_lot,
    :equip,
    :two_hand,
    :grade_type,
    :demand_lv,
    :use_class,
    :buy_price,
    :sell_price,
    :buy_demand_lv,
    :buy_fame,
    :buy_g_token,
    :buy_gb_coin,
    :weapon_type,
    :bt_inx,
    :item_func,
    :item_use_skill
  ]
  defstruct @enforce_keys

  @type class :: unquote(@classes |> Map.values() |> Enum.sort() |> Enum.reduce(&{:|, [], [&2, &1]}))
  @type type :: unquote(@types |> Map.values() |> Enum.sort() |> Enum.reduce(&{:|, [], [&2, &1]}))
  @type equip :: unquote(@equips |> Map.values() |> Enum.sort() |> Enum.reduce(&{:|, [], [&2, &1]}))
  @type item_func :: unquote(@item_funcs |> Map.values() |> Enum.sort() |> Enum.reduce(&{:|, [], [&2, &1]}))

  @type t :: %__MODULE__{
          id: integer(),
          inx_name: binary(),
          type: type(),
          class: class(),
          max_lot: integer(),
          equip: equip(),
          two_hand: integer(),
          grade_type: integer(),
          demand_lv: integer(),
          use_class: integer(),
          buy_price: integer(),
          sell_price: integer(),
          buy_demand_lv: integer(),
          buy_fame: integer(),
          buy_g_token: integer(),
          buy_gb_coin: integer(),
          weapon_type: integer(),
          bt_inx: integer(),
          item_func: item_func(),
          item_use_skill: binary()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ItemInfo.shn"},
      key: :id,
      columns: [
        id: {"ID", :integer},
        inx_name: {"InxName", :string},
        type: {"Type", {:enum, @types}},
        class: {"Class", {:enum, @classes}},
        max_lot: {"MaxLot", :integer},
        equip: {"Equip", {:enum, @equips}},
        two_hand: {"TwoHand", :integer},
        grade_type: {"ItemGradeType", :integer},
        demand_lv: {"DemandLv", :integer},
        use_class: {"UseClass", :integer},
        buy_price: {"BuyPrice", :integer},
        sell_price: {"SellPrice", :integer},
        buy_demand_lv: {"BuyDemandLv", :integer},
        buy_fame: {"BuyFame", :integer},
        buy_g_token: {"BuyGToken", :integer},
        buy_gb_coin: {"BuyGBCoin", :integer},
        weapon_type: {"WeaponType", :integer},
        bt_inx: {"BT_Inx", :integer},
        item_func: {"ItemFunc", {:enum, @item_funcs}},
        item_use_skill: {"ItemUseSkill", :string}
      ],
      indexes: [:inx_name],
      references: [id: GameData.ItemInfoServer, bt_inx: GameData.BelongTypeInfo, use_class: GameData.UseClassTypeInfo]
    }
  end

  @doc "The equipment slot of an `equip` value: its number in `ItemEquipEnum`."
  @spec equip_slot(equip()) :: 0..29
  for {slot, equip} <- @equips do
    def equip_slot(unquote(equip)), do: unquote(slot)
  end
end
