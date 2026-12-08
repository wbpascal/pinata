defmodule Zone.ShopTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.MenuShopopentableItemCmd
  alias Proto.Packets.MenuShopopentableSkillCmd
  alias Proto.Packets.MenuShopopentableWeaponCmd

  @transcript Path.expand("../replay/transcripts/26_11_15_buy-equip-storage-sell.txt", __DIR__)

  # the payload of a server packet of the transcript, by file line (1-based)
  defp payload(line, opcode) do
    [_time, _conn, "S", ^opcode, hex | _rest] =
      @transcript |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.split(" ")

    Base.decode16!(hex, case: :lower)
  end

  defp id(name), do: List.last(GameData.lookup(GameData.ItemInfo, :inx_name, name)).id

  test "the 0x3C0B of Zach equals the captured window (capture-validation §8.1)" do
    assert {:ok, goods} = Zone.Shop.goods("RouWeaponTitleMctZach")
    assert length(goods) == 21
    assert <<0x0B, 0x3C, body::binary>> = Proto.encode(Zone.Shop.window(:weapon_title, 17_087, goods))
    assert body == payload(330, "0x3C0B")
  end

  test "the 0x3C09 of Blacksmith James equals the captured window" do
    assert {:ok, goods} = Zone.Shop.goods("RouSmithJames")
    assert length(goods) == 62
    assert <<0x09, 0x3C, body::binary>> = Proto.encode(Zone.Shop.window(:weapon, 17_084, goods))
    assert body == payload(134, "0x3C09")
  end

  test "the window packet of each kind" do
    goods = [{0, 10_000}, {6, 10_003}]
    items = <<0, 0x10, 0x27, 6, 0x13, 0x27>>

    assert %MenuShopopentableItemCmd{item_num: 2, npc_handle: 5, items: ^items} = Zone.Shop.window(:item, 5, goods)
    assert %MenuShopopentableItemCmd{} = Zone.Shop.window(:weapon_title, 5, goods)
    assert %MenuShopopentableWeaponCmd{item_num: 2, items: ^items} = Zone.Shop.window(:weapon, 5, goods)
    assert %MenuShopopentableSkillCmd{item_num: 2, items: ^items} = Zone.Shop.window(:skill, 5, goods)
    assert %MenuShopopentableItemCmd{item_num: 0, items: ""} = Zone.Shop.window(:item, 5, [])
  end

  test "a merchant without a shop list has no goods" do
    assert Zone.Shop.goods("UrgSwaItemMct") == :error
    assert Zone.Shop.goods("NoSuchMerchant") == :error
  end

  test "a name with no item is left out and still counts its slot" do
    # BeraSkillHal Tab06, Rec 2: ManaBurn11, ManaBurn12, ManaBurn13 (no item), -, -, -
    assert {:ok, goods} = Zone.Shop.goods("BeraSkillHal")
    index = Enum.find_index(goods, &(&1 == {13, id("ManaBurn12")}))
    assert Enum.at(goods, index - 1) == {12, id("ManaBurn11")}
    {next_slot, _id} = Enum.at(goods, index + 1)
    assert next_slot != 14
  end

  test "only the tables named TabNN are tabs of the window" do
    assert {:ok, goods} = Zone.Shop.goods("HednisSkillGrunt")
    ids = Enum.map(goods, &elem(&1, 1))
    # Mining is only in Tab08.2
    refute id("Mining") in ids
    assert id("ClawMastery03") in ids
  end

  test "the kind of a merchant" do
    row = hd(GameData.all(GameData.ShineNpc))
    assert Zone.Shop.kind(%{row | role: "Merchant", role_arg: "Item"}) == {:ok, :item}
    assert Zone.Shop.kind(%{row | role: "Merchant", role_arg: "WeaponTitle"}) == {:ok, :weapon_title}
    assert Zone.Shop.kind(%{row | role: "Merchant", role_arg: "Weapon"}) == {:ok, :weapon}
    assert Zone.Shop.kind(%{row | role: "Merchant", role_arg: "Skill"}) == {:ok, :skill}
    assert Zone.Shop.kind(%{row | role: "Merchant", role_arg: "SoulStone"}) == :error
    assert Zone.Shop.kind(%{row | role: "Merchant", role_arg: "Guild"}) == :error
    assert Zone.Shop.kind(%{row | role: "StoreManager", role_arg: "-"}) == :error
  end

  test "the problems of the 2016 shop lists" do
    assert Zone.Shop.problems() == [
             "merchant UrgSwaItemMct sells nothing: no shop list in tables/NPCItemList",
             "shop list of BeraSkillHal: no item named ManaBurn13, left out"
           ]
  end
end
