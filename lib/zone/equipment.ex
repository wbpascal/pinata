defmodule Zone.Equipment do
  @moduledoc """
  The Zone's view of a character's equipment (`Persistence.Equipment`): the `ItemInfo` class of a worn item and the
  brief packet that shows it to a client (Z04 §1, Z18 §4.3). The class decides the packet: a weapon `0x1C05`, an
  armour or shield `0x1C03`, a decoration `0x1C02`, an amulet or bracelet nothing, anything else `0x1C04` (an empty
  slot).
  """

  alias Persistence.Equipment
  alias Proto.Packets.BriefinfoChangedecorateCmd
  alias Proto.Packets.BriefinfoChangeupgradeCmd
  alias Proto.Packets.BriefinfoChangeweaponCmd
  alias Proto.Packets.BriefinfoUnequipCmd

  @type class :: integer() | :unknown

  @doc "The `ItemInfo` class of an item, `:unknown` without a row."
  @spec class(non_neg_integer()) :: class()
  def class(item_id) do
    case GameData.fetch(GameData.ItemInfo, item_id) do
      {:ok, %{class: class}} -> class
      :error -> :unknown
    end
  end

  @doc "The briefs of every worn item, in slot order, each by its `ItemInfo` class (`brief/3`)."
  @spec briefs(non_neg_integer(), Equipment.t()) :: [struct()]
  def briefs(handle, %Equipment{} = equipment),
    do: Enum.flat_map(Equipment.worn(equipment), &brief(handle, &1, class(&1.item_id)))

  @doc "The brief packets that show one worn item of the given class."
  @spec brief(non_neg_integer(), Equipment.worn(), class()) :: [struct()]
  # Z18-B10: the original leaves the slot of 0x1C05 unwritten; we write the slot.
  def brief(h, i, 5),
    do: [
      %BriefinfoChangeweaponCmd{
        handle: h,
        item: i.item_id,
        upgrade: i.upgrade,
        slot: i.slot,
        current_mob_id: 0xFFFF,
        current_kill_level: 0xFF
      }
    ]

  def brief(h, i, class) when class in [6, 7, 8],
    do: [%BriefinfoChangeupgradeCmd{handle: h, item: i.item_id, upgrade: i.upgrade, slot: i.slot}]

  def brief(h, i, class) when class in [10, 26, 37],
    do: [%BriefinfoChangedecorateCmd{handle: h, item: i.item_id, slot: i.slot}]

  # amulet and bracelet: not shown on the character
  def brief(_h, _i, class) when class in [4, 38], do: []
  def brief(h, i, _class), do: [%BriefinfoUnequipCmd{handle: h, slot: i.slot}]
end
