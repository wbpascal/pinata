defmodule Zone.Equipment do
  @moduledoc """
  The Zone's view of a character's equipment (`Persistence.Equipment`): the `ItemInfo` class of a worn item and the
  brief packet that shows it to a client (Z04 §1, Z18 §4.3). The class decides the packet: a weapon `0x1C05`, an
  armour or shield `0x1C03`, a decoration `0x1C02`, an amulet or bracelet nothing, anything else `0x1C04` (an empty
  slot).

  `change_briefs/2` gives the briefs of a changed equipment (`Zone.Equip`): one per changed slot, a `0x1C04` for an
  emptied slot.
  """

  alias Persistence.Equipment
  alias Proto.Packets.BriefinfoChangedecorateCmd
  alias Proto.Packets.BriefinfoChangeupgradeCmd
  alias Proto.Packets.BriefinfoChangeweaponCmd
  alias Proto.Packets.BriefinfoUnequipCmd

  @type class :: GameData.ItemInfo.class() | :unknown
  @typedoc "The new content of one equipment slot, as others see it."
  @type change :: {Equipment.slot(), :empty | Equipment.item()}

  # Every class that shows nothing special: the last clause of brief/3, without a catch-all on the closed set.
  @unequip_classes [
    :unknown,
    :bytelot,
    :wordlot,
    :dwrdlot,
    :questitem,
    :furniture,
    :skillscroll,
    :recallscroll,
    :binditem,
    :upsource,
    :itemchest,
    :wtlicence,
    :kq,
    :houseskin,
    :upred,
    :upblue,
    :kqstep,
    :feed,
    :riding,
    :amount,
    :upgold,
    :actionitem,
    :gbcoin,
    :capsule,
    :closedcard,
    :opencard,
    :money,
    :noeffect,
    :enchant,
    :activeskill,
    :pup
  ]

  @doc "The `ItemInfo` class of an item, `:unknown` for an unknown item (no `ItemInfo` or `ItemInfoServer` row)."
  @spec class(non_neg_integer()) :: class()
  def class(item_id) do
    case GameData.item(item_id) do
      {:ok, {%{class: class}, _server}} -> class
      :error -> :unknown
    end
  end

  @doc "The briefs of every worn item, in slot order, each by its `ItemInfo` class (`brief/3`)."
  @spec briefs(non_neg_integer(), Equipment.t()) :: [struct()]
  def briefs(handle, %Equipment{} = equipment),
    do: Enum.flat_map(Equipment.worn(equipment), &brief(handle, &1, class(&1.item_id)))

  @doc """
  The briefs of an equipment change, in the order of the changes: `{slot, :empty}` is a `0x1C04` for the slot, an item
  is the brief of its class (`brief/3`; an amulet or bracelet shows nothing).
  """
  @spec change_briefs(non_neg_integer(), [change()]) :: [struct()]
  def change_briefs(handle, changes) do
    Enum.flat_map(changes, fn
      {slot, :empty} -> [%BriefinfoUnequipCmd{handle: handle, slot: slot}]
      {slot, %{item_id: id, upgrade: up}} -> brief(handle, %{slot: slot, item_id: id, upgrade: up}, class(id))
    end)
  end

  @doc "The brief packets that show one worn item of the given class."
  @spec brief(non_neg_integer(), Equipment.worn(), class()) :: [struct()]
  # Z18-B10: the original leaves the slot of 0x1C05 unwritten; we write the slot.
  def brief(h, i, :weapon),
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

  def brief(h, i, class) when class in [:armor, :shield, :boot],
    do: [%BriefinfoChangeupgradeCmd{handle: h, item: i.item_id, upgrade: i.upgrade, slot: i.slot}]

  def brief(h, i, class) when class in [:decoration, :cosweapon, :cosshield],
    do: [%BriefinfoChangedecorateCmd{handle: h, item: i.item_id, slot: i.slot}]

  # amulet and bracelet: not shown on the character
  def brief(_h, _i, class) when class in [:amulet, :bracelet], do: []
  def brief(h, i, class) when class in @unequip_classes, do: [%BriefinfoUnequipCmd{handle: h, slot: i.slot}]
end
