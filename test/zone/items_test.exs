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

  defp items(rows, cen \\ 0), do: Items.new(@owner, %{cen: cen, hp_stones: 0, sp_stones: 0, instances: rows})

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

  test "take_one/2: lot 1 empties the cell" do
    items = items([row(9, 2, 30_175)])
    {:ok, instance} = Items.fetch(items, 9, 2)
    assert {items, :empty} = Items.take_one(items, instance)
    assert Items.fetch(items, 9, 2) == {:error, :empty}
  end

  test "take_one/2: lot 3 leaves lot 2 in the cell and on the wire" do
    items = items([row(9, 2, 30_175, %{lot: 3})])
    {:ok, instance} = Items.fetch(items, 9, 2)
    assert {items, %Instance{lot: 2} = left} = Items.take_one(items, instance)
    assert Items.fetch(items, 9, 2) == {:ok, left}
    assert hex(Items.cell_change({9, 2}, {9, 2}, left)) == "0130" <> "02240224df7502"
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

  test "belong/1: the row of bt_inx, row 0 for an unbound instance of a put_on_belonged row" do
    belong = fn item_id, fields ->
      {:ok, i} = items([row(9, 0, item_id, fields)]) |> Items.fetch(9, 0)
      {:ok, b} = Items.belong(i)
      {b.bt_inx, b.no_drop, b.no_delete}
    end

    assert belong.(0, %{}) == {0, 0, 0}
    assert belong.(2530, %{lot: 3}) == {5, 1, 0}
    assert belong.(3487, %{}) == {7, 1, 1}
    assert belong.(4040, %{}) == {0, 0, 0}
    assert {9, _no_drop, _no_delete} = belong.(4040, %{attributes: %{"bound" => true}})
  end

  test "stored/1 gives the stored form, delete/3 empties the cell" do
    fields = %{lot: 7, upgrade: 0, expires_at: nil, attributes: %{}}
    items = items([row(9, 5, 3203, fields), row(9, 6, 3203)])
    {:ok, i} = Items.fetch(items, 9, 5)
    assert Items.stored(i) == row(9, 5, 3203, fields)
    deleted = Items.delete(items, 9, 5)
    assert {:error, :empty} = Items.fetch(deleted, 9, 5)
    assert {:ok, _} = Items.fetch(deleted, 9, 6)
    assert Items.delete(deleted, 9, 5) == deleted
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

  test "take_one/2: lot 13 becomes 12 in instance and attribute; lot 1 empties the cell" do
    items = items([row(9, 0, 3500, %{lot: 13}), row(9, 2, 3500)])
    {:ok, stack} = Items.fetch(items, 9, 0)
    {:ok, last} = Items.fetch(items, 9, 2)

    assert {items, %Instance{lot: 12, attr: %ItemAttr.Lot{lot: 12}} = taken} = Items.take_one(items, stack)
    assert Items.fetch(items, 9, 0) == {:ok, taken}

    assert {items, :empty} = Items.take_one(items, last)
    assert Items.fetch(items, 9, 2) == {:error, :empty}
    assert Items.fetch(items, 9, 0) == {:ok, taken}
  end

  describe "fresh_gm/2, the GM item creation path" do
    # the 0x3001 item bytes (item ID, attribute) of the &makeitem answers of the captures
    @made [
      # 26_11_16_46_items-merge-buyback-refusals, 0x3001 after the &makeitem at 1794850711.12
      {"LeatherBoots", "000000000000000000000000000001"},
      # same transcript, after 1794850714.16
      {"NormalEar117", "97fc0000000000000000000000010000000000000000000000000000000000000000000000000001"},
      # same transcript, after 1794850717.27 (stale bytes in user_title, Z12)
      {"BroadSword",
       "fc0000000000000000ffff00000000ffff00000000ffff00000000ffff0000000000000000000000eb20d8a6010000000f00" <>
         "ffffffffffffffffff0000000000000001"},
      # 26_12_04_53_items-bound-storage-arrange-equip-briefs, after 1796580276.45
      {"WoodenShield", "c80000000000000000000000000001"}
    ]

    # 26_11_15_21_items-drop-split-storage-use-shop, after 1794763210.89: rolled one random option
    @skull_ring "9b080000000000000000000000010000000000000000000000000000000000000000000000000003000100"

    defp made(name, lot \\ :full) do
      {:ok, id} = Items.id_of(name)
      {:ok, fresh} = Items.fresh_gm(id, lot)
      row = Map.merge(fresh, %{key: 77, box: 9, slot: 4})
      {:ok, items, instance} = Items.put_stored(items([]), row)
      assert Items.fetch(items, 9, 4) == {:ok, instance}
      instance
    end

    defp captured(hex) do
      <<id::little-16, attr::binary>> = Base.decode16!(hex, case: :lower)
      {:ok, attr} = ItemAttr.decode(class(id), attr)
      {id, attr}
    end

    test "equipment and an amulet equal the captured attributes" do
      for {name, hex} <- @made do
        {id, attr} = captured(hex)
        attr = if Map.has_key?(attr, :user_title), do: %{attr | user_title: ""}, else: attr
        assert %Instance{item_id: ^id, lot: 1, upgrade: 0, expires_at: nil, attr: ^attr} = made(name), name
      end

      # the captured SkullRing rolled a random option; Pinata rolls none
      {2203, attr} = captured(@skull_ring)
      assert attr.options != []
      assert made("SkullRing").attr == %{attr | option_flag: 1, options: []}
    end

    test "the lot: MaxLot by default, 1 .. MaxLot by -l, ignored for a class without lot" do
      {:ok, {%{max_lot: 50}, _server}} = GameData.item(3500)
      assert %Instance{item_id: 3500, lot: 50, attr: %ItemAttr.Lot{lot: 50}} = made("BestLowHpPotion")
      assert %Instance{lot: 10, attr: %ItemAttr.Lot{lot: 10}} = made("BestLowHpPotion", 10)
      assert %Instance{lot: 1} = made("BestLowHpPotion", 1)
      assert Items.fresh_gm(3500, 0) == {:error, {:lot, 50}}
      assert Items.fresh_gm(3500, 51) == {:error, {:lot, 50}}
      assert Items.fresh_gm(3500, -3) == {:error, {:lot, 50}}

      {:ok, boots} = Items.id_of("LeatherBoots")
      assert Items.fresh_gm(boots, 0) == Items.fresh_gm(boots, :full)
      assert Items.fresh_gm(boots, 9999) == Items.fresh_gm(boots, :full)
    end

    test "unknown items, unknown names and classes not built yet" do
      assert Items.id_of("NoSuchItemName") == :error
      assert Items.fresh_gm(@no_row, :full) == {:error, :unknown_item}

      riding =
        GameData.ItemInfo |> GameData.all() |> Enum.find(&(&1.class == :riding and GameData.item(&1.id) != :error))

      assert Items.fresh_gm(riding.id, :full) == {:error, {:class_not_built, :riding}}
    end

    test "of several rows with one name the last" do
      {name, rows} =
        GameData.ItemInfo
        |> GameData.all()
        |> Enum.group_by(& &1.inx_name)
        |> Enum.find(fn {_name, rows} -> length(rows) > 1 end)

      assert Items.id_of(name) == {:ok, List.last(rows).id}
    end
  end

  test "free_slot/1: the lowest free cell of 48; skipped occupants keep theirs" do
    assert Items.free_slot(items([])) == {:ok, 0}
    assert Items.free_slot(items([row(9, 0, 3500), row(9, 1, 3500), row(9, 3, 3500), row(8, 2, 1250)])) == {:ok, 2}
    assert Items.free_slot(items([row(9, 0, @no_row), row(9, 1, 1250, %{attributes: %{"bogus" => 1}})])) == {:ok, 2}
    full = items(for(slot <- 0..47, do: row(9, slot, 3500)))
    assert Items.free_slot(full) == :error
    assert Items.free_slot(items(for(slot <- 0..46, do: row(9, slot, 3500)) ++ [row(9, 48, 3500)])) == {:ok, 47}
  end

  test "put_stored/2 refuses unreadable instances; delete/3, put_cen/2, max_cen/0" do
    items = items([row(9, 0, 3500), row(8, 10, 1250)], 5)
    assert Items.put_stored(items, row(9, 1, @no_row)) == {:error, :unknown}
    assert Items.put_stored(items, row(9, 1, 1250, %{attributes: %{"bogus" => 1}})) == {:error, :invalid}

    deleted = Items.delete(items, 9, 0)
    assert Items.fetch(deleted, 9, 0) == {:error, :empty}
    assert {:ok, _} = Items.fetch(deleted, 8, 10)
    assert Items.put_cen(items, 700).cen == 700
    assert Items.max_cen() == 9_223_372_036_854_775_807
  end

  test "put/2 and delete/3 replace and empty a cell" do
    items = items([row(9, 0, 3500, %{lot: 10}), row(9, 1, @no_row)])
    {:ok, a} = Items.fetch(items, 9, 0)
    moved = %{a | slot: 4}

    items = items |> Items.delete(9, 0) |> Items.put(moved)
    assert Items.fetch(items, 9, 0) == {:error, :empty}
    assert Items.fetch(items, 9, 4) == {:ok, moved}

    # put/2 replaces any occupant, delete/3 removes a skipped one too
    items = Items.put(items, %{a | slot: 1})
    assert {:ok, %Instance{slot: 1}} = Items.fetch(items, 9, 1)
    assert Items.fetch(Items.delete(items, 9, 1), 9, 1) == {:error, :empty}
    assert Items.delete(items, 9, 30) == items
  end

  test "first_empty/3: the lowest slot without an occupant; skipped instances occupy their cell" do
    items =
      items([row(9, 0, 3500), row(9, 1, @no_row), row(9, 2, 1250, %{attributes: %{"bogus" => 1}}), row(8, 3, 1250)])

    assert Items.first_empty(items, 9, 48) == {:ok, 3}
    assert Items.first_empty(items, 8, 48) == {:ok, 0}
    assert Items.first_empty(items, 9, 3) == :error
    assert Items.first_empty(items([]), 9, 48) == {:ok, 0}
  end

  test "stackable?/1: a lot attribute" do
    items = items([row(9, 0, 3500, %{lot: 10}), row(9, 1, 1250)])
    {:ok, potion} = Items.fetch(items, 9, 0)
    {:ok, weapon} = Items.fetch(items, 9, 1)
    assert Items.stackable?(potion)
    refute Items.stackable?(weapon)
  end

  test "with_lot/2 sets the lot of the field and of the attribute" do
    {:ok, potion} = Items.fetch(items([row(9, 0, 3500, %{lot: 10})]), 9, 0)
    assert %Instance{lot: 4, attr: %ItemAttr.Lot{lot: 4}} = Items.with_lot(potion, 4)
    assert Items.cell_change({9, 0}, {9, 0}, Items.with_lot(potion, 6)) |> hex() == "013000240024ac0d06"
  end

  describe "the account storage" do
    defp loaded_rows, do: [row(6, 0, 750), row(6, 35, 3500, %{lot: 20}), row(6, 36, 3004), row(6, 3, @no_row)]

    test "open_storage/2 puts one occupant per row and the cen; close_storage/1 drops both" do
      base = items([row(9, 0, 3500, %{lot: 3}), row(6, 9, 750)])
      opened = Items.open_storage(base, %{cen: 1000, instances: loaded_rows()})

      assert opened.storage_cen == 1000
      # the old cells of box 6 are replaced, box 9 is kept
      assert {:error, :empty} = Items.fetch(opened, 6, 9)
      assert {:ok, %Instance{item_id: 750}} = Items.fetch(opened, 6, 0)
      assert {:error, :unknown} = Items.fetch(opened, 6, 3)
      assert {:ok, %Instance{}} = Items.fetch(opened, 9, 0)

      closed = Items.close_storage(opened)
      assert closed.storage_cen == :closed
      assert closed.cells == base.cells |> Map.delete({6, 9})
      assert Items.close_storage(closed) == closed
      assert items([]).storage_cen == :closed
    end

    test "put_storage_cen/2, storage_size/0 and storage_pages/0" do
      opened = Items.open_storage(items([]), %{cen: 5, instances: []})
      assert Items.put_storage_cen(opened, 9).storage_cen == 9
      assert {Items.storage_size(), Items.storage_pages()} == {72, 4}
    end

    test "storage_packets/1: four pages in order, page borders at 35 and 36, no unknown item, one byte 0" do
      opened = Items.open_storage(items([]), %{cen: 1000, instances: loaded_rows()})
      packets = Items.storage_packets(opened)

      assert Enum.map(packets, &{&1.cen, &1.pages, &1.page, &1.open_type, &1.count}) ==
               [{1000, 0x10, 0, 0, 2}, {1000, 0x10, 1, 0, 1}, {1000, 0x10, 2, 0, 0}, {1000, 0x10, 3, 0, 0}]

      [page0, page1, page2, _page3] = packets
      assert page2.items == <<0>>
      assert :binary.last(page0.items) == 0

      # the record of 3500 x 20 in slot 35 is the one of 0x1047: size, location 0x1823, item, lot
      assert page0.items =~ <<0x05, 0x23, 0x18, 0xAC, 0x0D, 0x14, 0>>
      assert page1.count == 1
      assert binary_part(page1.items, 1, 2) == <<0x24, 0x18>>
    end

    test "skipped/2 counts one box" do
      opened = Items.open_storage(items([row(9, 0, @no_row)]), %{cen: 0, instances: loaded_rows()})
      assert Items.skipped(opened, 6) == %{unknown: 1, invalid: 0}
      assert Items.skipped(opened, 9) == %{unknown: 1, invalid: 0}
      assert Items.skipped(opened) == %{unknown: 2, invalid: 0}
      assert Items.skipped(opened, 8) == %{unknown: 0, invalid: 0}
    end
  end
end
