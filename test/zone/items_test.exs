defmodule Zone.ItemsTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.ItemAttr
  alias Zone.Items
  alias Zone.Items.Instance

  @no_row 65_535
  @owner %{world_id: 0, account_id: 1, character_id: 2}

  # the 0x1047 of the worn default weapon 1250 in slot 10: index 33 of 26_11_15_walk-run-portals with its flag
  # byte 0x49 cleared to 0x01 (bits 1 to 7 are unwritten in the original, Z12 §6.7)
  @weapon_box Base.decode16!(
                "010801450a20e20400000000000000ffff00000000ffff00000000ffff00000000ffff000000000000000000000000" <>
                  "000000000000000000ffffffffffffffffff0000000000000000",
                case: :lower
              )

  defp row(box, slot, item_id, fields \\ %{}) do
    Map.merge(
      %{
        key: box * 10_000 + slot + 1,
        box: box,
        slot: slot,
        item_id: item_id,
        lot: 1,
        upgrade: 0,
        expires_at: nil,
        attributes: %{}
      },
      fields
    )
  end

  defp items(rows, cen \\ 0), do: Items.new(@owner, %{cen: cen, instances: rows})

  defp class(item_id) do
    {:ok, {%{class: class}, _server}} = GameData.item(item_id)
    class
  end

  defp hex(packet), do: packet |> Proto.encode() |> Base.encode16(case: :lower)

  test "new/2: the occupants, fetch/3, skipped/1, equipment/1 and the cen" do
    assert GameData.fetch(GameData.ItemInfo, @no_row) == :error

    items =
      items(
        [
          row(8, 10, 1250, %{upgrade: 2}),
          row(8, 12, @no_row),
          row(9, 5, 3203, %{lot: 50}),
          row(9, 0, 1250),
          row(9, 1, 1250, %{attributes: %{"bogus" => 1}}),
          row(9, -1, 3203)
        ],
        99_999_634_524
      )

    assert items.cen == 99_999_634_524
    assert items.owner == @owner
    assert Enum.map(Items.instances(items, 9), &{&1.slot, &1.item_id, &1.lot}) == [{0, 1250, 1}, {5, 3203, 50}]
    assert [%Instance{slot: 10, item_id: 1250, upgrade: 2, key: 80_011}] = Items.instances(items, 8)

    assert {:ok, %Instance{item_id: 3203, lot: 50, attr: %{lot: 50}}} = Items.fetch(items, 9, 5)
    assert {:error, :empty} = Items.fetch(items, 9, 2)
    assert {:error, :unknown} = Items.fetch(items, 8, 12)
    assert {:error, :invalid} = Items.fetch(items, 9, 1)
    assert {:error, :invalid} = Items.fetch(items, 9, -1)

    assert Items.skipped(items) == %{unknown: 1, invalid: 2}
    assert Persistence.Equipment.worn(Items.equipment(items)) == [%{slot: 10, item_id: 1250, upgrade: 2}]
  end

  test "box_packets/1: nothing for empty boxes" do
    assert Items.box_packets(items([])) == []
    assert Items.box_packets(items([row(9, 0, @no_row)])) == []
  end

  test "box_packets/1: the captured record of a worn default weapon" do
    assert [packet] = Items.box_packets(items([row(8, 10, 1250)]))
    assert Proto.Packets.CharClientItemCmd.encode(packet) == @weapon_box
    assert byte_size(@weapon_box) == 73
  end

  test "box_packets/1: box 9 before box 8" do
    packets = Items.box_packets(items([row(8, 10, 1250), row(9, 3, 3203, %{lot: 50})]))
    assert Enum.map(packets, &{&1.box, &1.count, &1.flag}) == [{9, 1, 1}, {8, 1, 1}]
    assert Enum.at(packets, 0).items == <<5, 0x03, 0x24, 0x83, 0x0C, 50>>
  end

  test "box_packets/1: a packet is closed after 8000 bytes, later packets of a box have flag 0" do
    packets = Items.box_packets(items(for slot <- 0..191, do: row(9, slot, 1250)))

    # a default weapon record is 70 bytes (datasize 69): the 115th record crosses 8000 bytes
    assert Enum.map(packets, &{&1.box, &1.count, &1.flag}) == [{9, 115, 1}, {9, 77, 0}]
    assert byte_size(Enum.at(packets, 0).items) == 115 * 70
    <<69, location::little-16, _::binary>> = Enum.at(packets, 1).items
    assert location == Items.location(9, 115)
  end

  test "box_packets/1: a packet holds at most 255 records" do
    packets = Items.box_packets(items(for slot <- 0..299, do: row(9, slot, 3203)))
    assert Enum.map(packets, &{&1.count, &1.flag}) == [{255, 1}, {45, 0}]
  end

  test "cell_change/3 against the captured payloads" do
    {:ok, attr} = ItemAttr.decode(class(3203), <<50>>)
    lot = %Instance{key: 1, box: 9, slot: 0, item_id: 3203, lot: 50, upgrade: 0, expires_at: nil, attr: attr}

    # 26_12_04_53, index 157
    assert hex(Items.cell_change({9, 0}, {9, 0}, lot)) == "0130" <> "00240024830c32"
    assert hex(Items.cell_change({9, 0}, {9, 0}, :empty)) == "0130" <> "00240024ffff"
  end

  test "equip_change/3 against the captured payloads" do
    # 26_11_15_idle_in_world, index 163
    assert hex(Items.equip_change(8, {8, 8}, :empty)) == "0230" <> "082008ffff"

    # 26_11_21_45, file line 429: weapon 1255 into slot 10 from inventory slot 1; the original leaves stale bytes
    # behind the NUL of the title (Z31-B4), we send 0
    captured =
      Base.decode16!(
        "01240ae70400000000000000ffff00000000ffff00000000ffff00000000ffff006f77b860ca00efa5b6001cef6f7701000000" <>
          "0f00ffffffffffffffffff0000000000000001",
        case: :lower
      )

    <<_exchange::16, 10, 1255::little-16, attr_bytes::binary>> = captured
    {:ok, attr} = ItemAttr.decode(class(1255), attr_bytes)
    weapon = %Instance{key: 1, box: 9, slot: 1, item_id: 1255, lot: 1, upgrade: 0, expires_at: nil, attr: attr}

    # the title starts at byte 32 of the payload (exchange, slot, item ID, 3 refine bytes, bound, kills, title mob)
    <<head::binary-size(33), _stale::binary-size(20), tail::binary>> = captured
    expected = head <> <<0::160>> <> tail

    assert Proto.Packets.ItemEquipchangeCmd.encode(Items.equip_change(10, {9, 1}, weapon)) == expected
  end

  test "an end time: the record shows the local time of expires_at" do
    expires_at = ~U[2026-11-15 21:30:00Z]
    items = items([row(9, 0, 1250, %{expires_at: expires_at})])
    assert {:ok, %Instance{expires_at: ^expires_at, attr: attr}} = Items.fetch(items, 9, 0)

    local = NaiveDateTime.from_erl!(Clock.local_time(DateTime.to_unix(expires_at)))
    assert attr.end_time == local
    {:ok, bytes} = ItemAttr.encode(%{ItemAttr.default(:weapon) | end_time: local})

    assert [%{items: <<_size, 0x00, 0x24, 1250::little-16, ^bytes::binary>>}] = Items.box_packets(items)
  end

  describe "the shared item helpers" do
    test "inventory_size/0 and first_empty/1" do
      assert Items.inventory_size() == 48
      assert Items.first_empty(items([])) == {:ok, 0}
      assert Items.first_empty(items([row(9, 0, 1250), row(9, 1, 1250)])) == {:ok, 2}
      assert Items.first_empty(items([row(9, 0, @no_row)])) == {:ok, 1}
      # the equipment does not count
      assert Items.first_empty(items([row(8, 0, 1250)])) == {:ok, 0}
      assert Items.first_empty(items(for slot <- 0..47, do: row(9, slot, 1250))) == :error
    end

    test "fresh/2: a weapon is identified without options, as captured" do
      {:ok, info} = GameData.fetch(GameData.ItemInfo, 751)
      assert {:ok, attr} = Items.fresh(info, 1)
      assert attr == %{ItemAttr.default(:weapon) | option_flag: 1}

      # 26_11_15_buy-equip-storage-sell, file line 142: the 0x3001 of the purchase of 751
      [_time, _conn, "S", "0x3001", hex] =
        "../replay/transcripts/26_11_15_buy-equip-storage-sell.txt"
        |> Path.expand(__DIR__)
        |> File.read!()
        |> String.split("\n")
        |> Enum.at(141)
        |> String.split(" ")

      <<_loc::binary-4, 0xEF, 0x02, captured::binary>> = Base.decode16!(hex, case: :lower)
      assert ItemAttr.encode(attr) == {:ok, Replay.Items.without_stale(751, captured)}
    end

    test "fresh/2: a stackable item gets the lot, boots the option flag, a bind item one portal" do
      {:ok, potion} = GameData.fetch(GameData.ItemInfo, 3500)
      assert Items.fresh(potion, 7) == {:ok, %ItemAttr.Lot{class: :bytelot, lot: 7}}

      {:ok, boots} = GameData.fetch(GameData.ItemInfo, 0)
      assert {:ok, attr} = Items.fresh(boots, 1)
      assert {:ok, bytes} = ItemAttr.encode(attr)
      assert byte_size(bytes) == 13
      assert :binary.last(bytes) == 1

      bind = struct!(potion, class: :binditem)
      assert {:ok, %ItemAttr.BindItem{portals: [{0xFFFF, 10_000, 10_000}]}} = Items.fresh(bind, 1)

      assert Items.fresh(struct!(potion, class: :riding), 1) == :error
      # a lot the wire field cannot hold
      assert Items.fresh(potion, 256) == :error
    end

    test "belong/2: the row of BT_Inx, row 0 for an unbound item that binds on wearing" do
      {:ok, boots} = GameData.fetch(GameData.ItemInfo, 0)
      {:ok, ring} = GameData.fetch(GameData.ItemInfo, 2257)
      {:ok, row0} = GameData.fetch(GameData.BelongTypeInfo, 0)
      {:ok, row9} = GameData.fetch(GameData.BelongTypeInfo, 9)
      assert row9.put_on_belonged == 1

      instance = fn attr ->
        %Instance{key: 1, box: 9, slot: 0, item_id: 0, lot: 1, upgrade: 0, expires_at: nil, attr: attr}
      end

      armor = ItemAttr.default(:boot)

      assert Items.belong(instance.(armor), boots) == {:ok, row0}
      assert {:ok, %{bt_inx: 6, no_sell: 1}} = Items.belong(instance.(ItemAttr.default(:amulet)), ring)
      assert Items.belong(instance.(armor), %{boots | bt_inx: 9}) == {:ok, row0}
      assert Items.belong(instance.(%{armor | bound: true}), %{boots | bt_inx: 9}) == {:ok, row9}
      assert Items.belong(instance.(armor), %{boots | bt_inx: 999}) == :error
    end

    test "put/2, delete/3, put_cen/2, with_lot/2" do
      items = items([row(9, 3, 3500, %{lot: 4})], 10)
      {:ok, stack} = Items.fetch(items, 9, 3)

      bigger = Items.with_lot(stack, 9)
      assert %Instance{lot: 9, attr: %ItemAttr.Lot{lot: 9}} = bigger

      moved = %{bigger | slot: 5}
      items = Items.put(items, moved)
      assert Items.fetch(items, 9, 5) == {:ok, moved}
      assert Items.fetch(items, 9, 3) == {:ok, stack}

      items = Items.delete(items, 9, 3)
      assert Items.fetch(items, 9, 3) == {:error, :empty}
      assert Items.put_cen(items, 77).cen == 77
    end
  end
end
