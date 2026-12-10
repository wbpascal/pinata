defmodule GameData.ItemServerEquipTypeInfo do
  @moduledoc """
  Schema of `ItemServerEquipTypeInfo.shn` (server data table): which equipment slot an item goes into and which other
  slots it covers, by the `ISET_Index` of its `ItemInfoServer` row (Z18 §4.2). One column per equipment slot; read a
  slot with `mark/2` and the slots that have a column with `slots/0`.

  A column holds 0 (the item does not touch the slot), 1 (the item goes into this slot) or 2 (the item also covers
  this slot: a worn piece in it comes off when the item is worn). Slots 0 and 2 to 5 of `ItemEquipEnum` have no
  column.

  `GameData.ItemInfoServer.iset_index` is not a declared reference: a reference would make every node that loads
  `ItemInfoServer` (the WorldManager too) load this table. The original treats an index without a row as "no slot"
  (`iet_GetArray` returns null), and so does `Zone.Equip`.
  """

  @behaviour GameData.Schema

  # the ItemEquipEnum number of each column, ascending (Z18 §4.2)
  @slot_fields [
    {1, :head},
    {6, :neckles},
    {7, :body},
    {8, :acc_body},
    {9, :acc_back},
    {10, :left_hand},
    {11, :acc_left_hand},
    {12, :right_hand},
    {13, :acc_right_hand},
    {14, :bracelet},
    {15, :ring_a},
    {16, :ring_b},
    {17, :cos_eff},
    {18, :acc_hip},
    {19, :pant},
    {20, :acc_pant},
    {21, :boot},
    {22, :acc_boot},
    {23, :ear},
    {24, :acc_mouth},
    {25, :mini_mon},
    {26, :acc_eye},
    {27, :acc_head},
    {28, :mini_mon_r},
    {29, :acc_shield}
  ]

  @enforce_keys [:iset_index | Enum.map(@slot_fields, &elem(&1, 1))]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          iset_index: integer(),
          neckles: integer(),
          head: integer(),
          ear: integer(),
          right_hand: integer(),
          body: integer(),
          left_hand: integer(),
          ring_a: integer(),
          pant: integer(),
          ring_b: integer(),
          boot: integer(),
          acc_boot: integer(),
          acc_pant: integer(),
          acc_body: integer(),
          acc_mouth: integer(),
          acc_eye: integer(),
          acc_head: integer(),
          acc_left_hand: integer(),
          acc_right_hand: integer(),
          acc_back: integer(),
          cos_eff: integer(),
          acc_hip: integer(),
          mini_mon: integer(),
          mini_mon_r: integer(),
          acc_shield: integer(),
          bracelet: integer()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ItemServerEquipTypeInfo.shn"},
      key: :iset_index,
      columns: [
        iset_index: {"ISET_Index", :integer},
        neckles: {"Equ_Neckles", :integer},
        head: {"Equ_Head", :integer},
        ear: {"Equ_Ear", :integer},
        right_hand: {"Equ_RightHand", :integer},
        body: {"Equ_Body", :integer},
        left_hand: {"Equ_LeftHand", :integer},
        ring_a: {"Equ_RingA", :integer},
        pant: {"Equ_Pant", :integer},
        ring_b: {"Equ_RingB", :integer},
        boot: {"Equ_Boot", :integer},
        acc_boot: {"Equ_AccBoot", :integer},
        acc_pant: {"Equ_AccPant", :integer},
        acc_body: {"Equ_AccBody", :integer},
        acc_mouth: {"Equ_AccMouth", :integer},
        acc_eye: {"Equ_AccEye", :integer},
        acc_head: {"Equ_AccHead", :integer},
        acc_left_hand: {"Equ_AccLeftHand", :integer},
        acc_right_hand: {"Equ_AccRightHand", :integer},
        acc_back: {"Equ_AccBack", :integer},
        cos_eff: {"Equ_CosEff", :integer},
        acc_hip: {"Equ_AccHip", :integer},
        mini_mon: {"Equ_MiniMon", :integer},
        mini_mon_r: {"Equ_MiniMon_R", :integer},
        acc_shield: {"Equ_AccShield", :integer},
        bracelet: {"Equ_Bracelet", :integer}
      ],
      indexes: [],
      references: []
    }
  end

  @doc "The equipment slots (`ItemEquipEnum` numbers) that have a column, ascending."
  @spec slots() :: [1..29]
  def slots, do: Enum.map(@slot_fields, &elem(&1, 0))

  @doc """
  The value of the row's column for an equipment slot: 1 when the item goes into the slot, 2 when it also covers it, 0
  when it does not touch it and for a slot without a column. The loader does not range-check the column; `Zone.Equip`
  treats any other value like 0.
  """
  @spec mark(t(), integer()) :: integer()
  for {slot, field} <- @slot_fields do
    def mark(%__MODULE__{} = row, unquote(slot)), do: Map.fetch!(row, unquote(field))
  end

  def mark(%__MODULE__{}, _slot), do: 0
end
