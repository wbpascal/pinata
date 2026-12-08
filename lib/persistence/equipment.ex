defmodule Persistence.Equipment do
  @moduledoc """
  The equipment of a character: its equipped items (box 8) keyed by slot (`ItemEquipEnum` number). `Persistence`
  hands it to WorldManager (`list_characters/2`, `create_character/1`); the Zone builds it from the loaded item
  instances (`Zone.Items.equipment/1`).

  The two reads `item_id/2` and `upgrade/2` give today's values for an empty slot (`0xFFFF` and 0). `look_slots/0`
  is the order of the 20 slots of the equipment look, shared by `AVATAR.equip` (`0x0C14`) and the equip field of
  `0x1C06`.
  """

  @enforce_keys [:items]
  defstruct @enforce_keys

  @type slot :: non_neg_integer()
  @type item :: %{item_id: non_neg_integer(), upgrade: non_neg_integer()}
  @type worn :: %{slot: slot(), item_id: non_neg_integer(), upgrade: non_neg_integer()}
  @type row :: %{
          :slot => slot(),
          :item_id => non_neg_integer(),
          :upgrade => non_neg_integer(),
          optional(atom()) => term()
        }
  @type t :: %__MODULE__{items: %{optional(slot()) => item()}}

  # the 20 slots of the equipment look (Equ_Head to Equ_AccShield), in the order of AVATAR.equip (0x0C14) and of
  # the equip field of 0x1C06
  @look_slots [1, 24, 12, 7, 10, 19, 21, 22, 20, 8, 27, 28, 26, 11, 13, 9, 17, 18, 25, 29]

  @doc "The equipment of a list of equipped items (maps or item rows with `slot`, `item_id` and `upgrade`)."
  @spec new([row()]) :: t()
  def new(items) when is_list(items) do
    %__MODULE__{items: Map.new(items, fn %{slot: s, item_id: i, upgrade: u} -> {s, %{item_id: i, upgrade: u}} end)}
  end

  @doc "The item id of a slot, `0xFFFF` for an empty slot."
  @spec item_id(t(), slot()) :: non_neg_integer()
  def item_id(%__MODULE__{items: items}, slot) do
    case items do
      %{^slot => %{item_id: id}} -> id
      %{} -> 0xFFFF
    end
  end

  @doc "The upgrade of a slot: its low four bits, 0 for an empty slot."
  @spec upgrade(t(), slot()) :: 0..15
  def upgrade(%__MODULE__{items: items}, slot) do
    case items do
      %{^slot => %{upgrade: u}} -> Bitwise.band(u, 0xF)
      %{} -> 0
    end
  end

  @doc "The worn items as `%{slot, item_id, upgrade}` maps, ordered by slot."
  @spec worn(t()) :: [worn()]
  def worn(%__MODULE__{items: items}) do
    items
    |> Enum.sort_by(fn {slot, _item} -> slot end)
    |> Enum.map(fn {slot, %{item_id: i, upgrade: u}} -> %{slot: slot, item_id: i, upgrade: u} end)
  end

  @doc "The 20 slots of the equipment look, in the order of `AVATAR.equip` (`0x0C14`) and of the equip field of `0x1C06`."
  @spec look_slots() :: [slot()]
  def look_slots, do: @look_slots
end
