defmodule Replay.ItemsTest do
  # The setups and the factory write the database.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Replay.Items
  alias Replay.Transcript

  @moduletag capture_log: true

  @transcripts Path.expand("transcripts", __DIR__)

  defp read(name), do: Transcript.read!(Path.join(@transcripts, name <> ".txt"))

  # the payload of a file line (file line = transcript index + 2)
  defp payload_at(name, line, opcode \\ 0x305C) do
    packet = Enum.find(read(name).packets, &(&1.index == line - 2))
    assert packet.opcode == opcode
    packet.payload
  end

  defp parse(lines),
    do: Transcript.parse!("# transcript of handwritten.pcapng\n# start 100.000000\n" <> lines <> "\n")

  defp admin_id do
    Persistence.Repo.active().one!(from a in "accounts", where: a.name == "admin", select: a.id)
  end

  defp character(id), do: Persistence.Repo.active().get!(Persistence.Character, id)

  # The stored rows give back the seeded wire bytes of every seed of the transcript's first Zone burst.
  defp assert_stored_attrs(name, owner) do
    seeds = Items.from_burst(read(name), "zone#1", owner)
    assert seeds != []

    for seed <- seeds do
      assert Factory.item_attr(owner, seed.box, seed.slot, TestClock) == Items.without_stale(seed.item_id, seed.attr),
             "#{inspect(owner)} box #{seed.box} slot #{seed.slot} item #{seed.item_id}"
    end
  end

  test "the size table agrees with every item record of the transcripts" do
    checked =
      for path <- Path.wildcard(Path.join(@transcripts, "*.txt")),
          %{dir: :server, opcode: opcode, payload: payload} <- Transcript.read!(path).packets,
          opcode in [0x1047, 0x3C08],
          reduce: 0 do
        n ->
          {count, rest, tail} =
            case {opcode, payload} do
              {0x1047, <<count, _box, _flag, rest::binary>>} -> {count, rest, 0}
              {0x3C08, <<_head::binary-size(11), count, rest::binary>>} -> {count, rest, 1}
            end

          {records, left} = Items.records(rest, count)
          assert byte_size(left) == tail, "#{Path.basename(path)} #{Base.encode16(payload)}"

          for r <- records,
              do: assert(Items.attr_size(r.item_id, r.attr) == byte_size(r.attr), "item #{r.item_id} in #{path}")

          n + length(records)
      end

    assert length(Path.wildcard(Path.join(@transcripts, "*.txt"))) == 18
    assert checked == 793
  end

  test "sell_tail/1 on captured 0x305C payloads" do
    assert Items.sell_tail(payload_at("26_11_15_buy-equip-storage-sell", 360)) == 5
    weapon = payload_at("26_11_16_46_items-merge-buyback-refusals", 314)
    assert <<_::16, 252::little-16, _::binary>> = weapon
    assert Items.sell_tail(weapon) == 69
    boots = payload_at("26_11_16_46_items-merge-buyback-refusals", 278)
    assert <<_::16, 0::little-16, _::binary>> = boots
    assert Items.sell_tail(boots) == 17
    unknown = Enum.find(0xFFFF..0//-1, &(GameData.fetch(GameData.ItemInfo, &1) == :error))
    assert Items.sell_tail(<<0::16, unknown::little-16, 0::808>>) == 4
  end

  test "title_stale/2 for cell changes and buy-back entries on captured payloads" do
    name = "26_11_16_46_items-merge-buyback-refusals"
    assert Items.title_stale(payload_at(name, 152, 0x3001), 4) == [{34, 20}]
    assert Items.title_stale(payload_at(name, 322, 0x3001), 4) == [{34, 20}]
    assert Items.title_stale(payload_at(name, 314), 2) == [{32, 20}]

    for line <- [147, 140, 143], do: assert(Items.title_stale(payload_at(name, line, 0x3001), 4) == [])
    assert Items.title_stale(payload_at(name, 278), 2) == []

    made = payload_at(name, 152, 0x3001)
    <<head::binary-size(33), _title::binary-size(21), rest::binary>> = made
    assert Items.title_stale(head <> "AB" <> <<0, 7::144>> <> rest, 4) == [{36, 18}]
    assert Items.title_stale(head <> String.duplicate("A", 21) <> rest, 4) == []

    <<cells::binary-size(4), 252::little-16, attr::binary>> = made
    path = {:ranges, &Items.title_stale(&1, 4)}

    assert Replay.Masks.zero(Proto.Packets.ItemCellchangeCmd, path, made) ==
             <<cells::binary, 252::little-16, Items.without_stale(252, attr)::binary>>

    assert Replay.Masks.zero(Proto.Packets.ItemCellchangeCmd, path, made) != made

    assert Replay.Masks.zero(Proto.Packets.ItemCellchangeCmd, path, head <> "AB" <> <<0, 7::144>> <> rest) ==
             head <> "AB" <> <<0::152>> <> rest

    global = Replay.Masks.global()
    assert Enum.any?(global, &match?({Proto.Packets.ItemCellchangeCmd, {:ranges, _}, _}, &1))
    assert Enum.any?(global, &match?({Proto.Packets.ItemSellItemInsertCmd, {:ranges, _}, _}, &1))
  end

  test "storage_pages_in_order/1 sorts each run of 0x3C08 and nothing else" do
    t = read("26_11_16_46_items-merge-buyback-refusals")

    pages = fn t, range ->
      for %{index: i, opcode: 0x3C08, payload: <<_::64, _, page, _::binary>>} <- t.packets, i in range, do: page
    end

    assert pages.(t, 185..188) == [2, 3, 0, 1]
    assert pages.(t, 595..598) == [3, 0, 1, 2]
    assert pages.(t, 832..835) == [0, 1, 2, 3]

    sorted = Items.storage_pages_in_order(t)
    for range <- [185..188, 595..598, 832..835], do: assert(pages.(sorted, range) == [0, 1, 2, 3])
    assert Enum.map(sorted.packets, &Map.delete(&1, :payload)) == Enum.map(t.packets, &Map.delete(&1, :payload))

    changed = for {a, b} <- Enum.zip(t.packets, sorted.packets), a.payload != b.payload, do: a.index
    assert changed == [185, 186, 187, 188, 595, 596, 597, 598]

    other =
      parse("""
      100.000000 zone#1 S 0x3C08 00000000000000001001000000
      100.000001 zone#2 S 0x3C08 00000000000000001000000000
      100.000002 zone#1 S 0x3C08 00000000000000001000000000
      """)

    assert Items.storage_pages_in_order(other) == other
  end

  test "title_stale/2 on captured 0x3001 and 0x3002 payloads, and the global masks that use it" do
    shop = "26_11_15_buy-equip-storage-sell"
    # the weapon 751 bought at 19.3 s and worn at 34.9 s: its title is a NUL and 20 stale bytes
    <<cell_head::binary-size(6), cell_attr::binary>> = cell = payload_at(shop, 142, 0x3001)
    <<equip_head::binary-size(5), equip_attr::binary>> = equip = payload_at(shop, 182, 0x3002)
    assert <<_::32, 751::little-16>> = cell_head
    assert <<_::24, 751::little-16>> = equip_head
    assert Items.title_stale(cell, 4) == [{34, 20}]
    assert Items.title_stale(equip, 3) == [{33, 20}]

    mask = fn mod ->
      assert [{^mod, path, reason}] = Enum.filter(Replay.Masks.global(), &(elem(&1, 0) == mod))
      assert reason =~ "uninitialised memory"
      path
    end

    cell_path = mask.(Proto.Packets.ItemCellchangeCmd)
    equip_path = mask.(Proto.Packets.ItemEquipchangeCmd)

    assert Replay.Masks.zero(Proto.Packets.ItemCellchangeCmd, cell_path, cell) ==
             cell_head <> Items.without_stale(751, cell_attr)

    assert Replay.Masks.zero(Proto.Packets.ItemEquipchangeCmd, equip_path, equip) ==
             equip_head <> Items.without_stale(751, equip_attr)

    assert Items.without_stale(751, cell_attr) != cell_attr

    # the starting weapon 750 (a title of 21 NUL: the range holds zeros), an empty cell, the item 3004 (no weapon), a short payload
    assert Items.title_stale(payload_at(shop, 183, 0x3001), 4) == [{34, 20}]
    assert Items.title_stale(payload_at(shop, 248, 0x3001), 4) == []
    assert Items.title_stale(payload_at(shop, 253, 0x3001), 4) == []
    assert Items.title_stale(<<0, 0, 0, 0, 751::little-16, 0::80>>, 4) == []

    # a title that fills its 21 bytes, and one whose only NUL is the last byte
    weapon = fn title -> <<0::32, 751::little-16, 0::size(0x1B * 8), title::binary, 0::64>> end
    assert Items.title_stale(weapon.(String.duplicate("a", 21)), 4) == []
    assert Items.title_stale(weapon.(String.duplicate("a", 20) <> <<0>>), 4) == []
    assert Items.title_stale(weapon.("abc" <> <<0>> <> String.duplicate("z", 17)), 4) == [{37, 17}]
  end

  test "from_burst/3 reads the 0x1047 of one connection" do
    t =
      parse("""
      100.000000 zone#1 S 0x1047 03091d0c0024b3b30000000000000000050124b90b011703249b94ee02ffecbb7600000000000000000000000000
      100.000001 zone#1 S 0x1047 010c7d0800301879ffecbb76
      100.000002 zone#1 S 0x1047 000fbd
      100.000003 zone#2 S 0x1047 01090b0c0024b3b30000000000000000
      """)

    owner = {:character, 5}

    assert Items.from_burst(t, "zone#1", owner) == [
             %{owner: owner, box: 9, slot: 0, item_id: 46_003, lot: 1, attr: <<0::64>>},
             %{owner: owner, box: 9, slot: 1, item_id: 3001, lot: 1, attr: <<1>>},
             %{
               owner: owner,
               box: 9,
               slot: 3,
               item_id: 38_043,
               lot: 1,
               attr: <<0xEE, 0x02, 0xFF, 0xEC, 0xBB, 0x76, 0::104>>
             },
             %{owner: owner, box: 12, slot: 0, item_id: 31_000, lot: 1, attr: <<0xFF, 0xEC, 0xBB, 0x76>>}
           ]

    t = parse("100.000000 zone#1 S 0x1047 01090b050024830c32")

    assert Items.from_burst(t, "zone#1", owner) == [
             %{owner: owner, box: 9, slot: 0, item_id: 3203, lot: 50, attr: <<50>>}
           ]
  end

  test "with_attrs/2 takes the attribute of the burst seed of the cell" do
    owner = {:character, 5}
    burst = [%{owner: owner, box: 9, slot: 0, item_id: 3001, lot: 1, attr: <<1>>}]

    assert Items.with_attrs([{owner, 9, 0, 3001, 1}, {owner, 9, 1, 3000, 1}, {{:account, 1}, 9, 0, 3001, 1}], burst) ==
             [
               %{owner: owner, box: 9, slot: 0, item_id: 3001, lot: 1, attr: <<1>>},
               %{owner: owner, box: 9, slot: 1, item_id: 3000, lot: 1, attr: nil},
               %{owner: {:account, 1}, box: 9, slot: 0, item_id: 3001, lot: 1, attr: nil}
             ]

    assert_raise ArgumentError, ~r/box 9 slot 0/, fn -> Items.with_attrs([{owner, 9, 0, 3000, 1}], burst) end
  end

  describe "factory and database comparison" do
    setup do
      :ok = Replay.Setups.login_logout()
      seed = %{owner: {:character, 2}, box: 9, slot: 4, item_id: 3500, lot: 7, attr: nil}
      assert Factory.item_instance(seed) == :stored
      %{admin: admin_id()}
    end

    @rows [{8, 8, 35_740, 1}, {8, 10, 1250, 1}, {8, 25, 30_817, 1}, {9, 4, 3500, 7}]

    test "item_instance/1, item_instances/1 and cen/1", %{admin: admin} do
      assert Factory.item_instances({:character, 2}) == @rows
      seed = %{owner: {:account, admin}, box: 6, slot: 0, item_id: 750, lot: 1, attr: nil}
      assert Factory.item_instance(seed) == :stored
      assert Factory.item_instances({:account, admin}) == [{6, 0, 750, 1}]
      assert Factory.item_attr({:character, 2}, 9, 4) == <<7>>
      assert Factory.cen(2) == 0
      assert Factory.storage_cen(admin) == 0
      assert Factory.put_storage_cen(admin, 1000) == :ok
      assert Factory.put_storage_cen(admin, 1500) == :ok
      assert Factory.storage_cen(admin) == 1500
      assert Factory.storage_cen(admin, 7) == 0
    end

    test "assert_database/1 passes on the exact lists and names every difference", %{admin: admin} do
      assert Items.assert_database(cen: [{2, 0}], items: [{{:character, 2}, Enum.reverse(@rows)}]) == :ok
      assert Items.assert_database([]) == :ok

      message = fn expected ->
        assert_raise(ExUnit.AssertionError, fn -> Items.assert_database(expected) end).message
      end

      lot = message.(items: [{{:character, 2}, List.replace_at(@rows, 3, {9, 4, 3500, 8})}])
      assert lot =~ "{:character, 2} missing: {9, 4, 3500, 8}"
      assert lot =~ "{:character, 2} unexpected: {9, 4, 3500, 7}"

      assert message.(items: [{{:character, 2}, @rows ++ [{9, 5, 3500, 1}]}]) =~
               "{:character, 2} missing: {9, 5, 3500, 1}"

      assert message.(items: [{{:character, 2}, Enum.drop(@rows, -1)}]) =~
               "{:character, 2} unexpected: {9, 4, 3500, 7}"

      assert message.(cen: [{2, 5}]) =~ "cen of character 2: expected 5, got 0"

      assert Items.assert_database(storage_cen: [{admin, 0}]) == :ok
      :ok = Factory.put_storage_cen(admin, 40)
      assert Items.assert_database(storage_cen: [{admin, 40}]) == :ok
      assert message.(storage_cen: [{admin, 0}]) =~ "storage cen of account #{admin}: expected 0, got 40"
    end
  end

  describe "setups" do
    test "items_drop_split_storage_use_shop" do
      :ok = Replay.Setups.items_drop_split_storage_use_shop()

      Items.assert_database(
        cen: [{5, 99_378}, {8, 0}],
        storage_cen: [{admin_id(), 0}],
        items: [
          {{:character, 5},
           [{8, 12, 751, 1}, {9, 0, 46_003, 1}, {9, 1, 3001, 1}, {9, 3, 38_043, 1}, {12, 0, 31_000, 1}]},
          {{:character, 8}, [{8, 12, 1750, 1}, {9, 0, 46_003, 1}, {12, 0, 31_000, 1}]},
          {{:character, 2}, [{8, 10, 1250, 1}]},
          {{:character, 7}, []}
        ]
      )

      assert %{level: 33, hp: 633, sp: 738} = character(5)
    end

    test "expired_item" do
      :ok = Replay.Setups.expired_item()

      items =
        [{8, 10, 1250, 1}] ++
          Enum.map(
            Enum.with_index([30_012, 30_095, 30_098, 30_121, 30_159]),
            fn {id, slot} -> {9, slot, id, 1} end
          ) ++
          [{9, 5, 30_168, 20}, {9, 6, 30_584, 20}, {9, 7, 30_586, 20}, {9, 8, 30_588, 20}] ++
          Enum.map(
            Enum.with_index(
              [
                30_715,
                30_818,
                38_029,
                35_738,
                32_235,
                32_409,
                32_411,
                32_309,
                32_412,
                32_413,
                32_414,
                13_517,
                13_510,
                13_503,
                14_031,
                14_024,
                14_017,
                14_010,
                0
              ],
              9
            ),
            fn {id, slot} -> {9, slot, id, 1} end
          ) ++ [{12, 0, 31_000, 1}, {12, 11, 31_053, 1}]

      assert length(items) == 31

      Items.assert_database(
        cen: [{2, 99_999_634_524}],
        storage_cen: [{admin_id(), 0}],
        items: [{{:character, 2}, items}, {{:character, 5}, [{8, 12, 751, 1}]}]
      )

      assert_stored_attrs("26_11_15_21c_expired-item", {:character, 2})

      boots =
        Persistence.Repo.active().one!(
          from i in Persistence.ItemInstance, where: i.character_id == 2 and i.box == 9 and i.slot == 27
        )

      assert boots.item_id == 0
      assert DateTime.compare(boots.expires_at, ~U[2020-01-02 00:00:00Z]) == :lt
    end

    test "items_merge_buyback_refusals" do
      :ok = Replay.Setups.items_merge_buyback_refusals()

      Items.assert_database(
        cen: [{11, 1000}],
        storage_cen: [{admin_id(), 0}],
        items: [
          {{:character, 11}, [{9, 0, 46_003, 1}, {12, 0, 31_000, 1}]},
          {{:character, 7}, [{8, 12, 57_363, 1}]},
          {{:account, admin_id()}, [{6, 0, 750, 1}, {6, 1, 3004, 1}, {6, 2, 3005, 1}]}
        ]
      )

      assert %{level: 20} = character(11)
    end

    test "items_bound_storage_arrange_equip_briefs" do
      :ok = Replay.Setups.items_bound_storage_arrange_equip_briefs()

      Items.assert_database(
        cen: [{17, 1000}, {18, 0}],
        storage_cen: [{admin_id(), 0}],
        items: [
          {{:character, 17}, [{9, 0, 3203, 50}, {9, 1, 3203, 40}, {9, 3, 3501, 10}, {12, 0, 31_000, 1}]},
          {{:character, 18}, [{9, 0, 46_003, 1}, {12, 0, 31_000, 1}]},
          {{:character, 8}, [{8, 12, 1750, 1}]},
          {{:account, admin_id()}, [{6, 0, 750, 1}, {6, 1, 3004, 1}, {6, 2, 3005, 1}, {6, 3, 3203, 20}]}
        ]
      )
    end

    test "buy_equip_storage_sell" do
      :ok = Replay.Setups.buy_equip_storage_sell()

      Items.assert_database(
        cen: [{5, 99_440}],
        storage_cen: [{admin_id(), 0}],
        items: [
          {{:character, 5},
           [
             {8, 12, 750, 1},
             {9, 0, 46_003, 1},
             {9, 1, 3000, 1},
             {9, 2, 3001, 1},
             {9, 3, 38_043, 1},
             {9, 4, 3005, 1},
             {9, 5, 3004, 1},
             {12, 0, 31_000, 1}
           ]}
        ]
      )

      assert %{level: 8, hp: 140, sp: 165} = character(5)
      assert_stored_attrs("26_11_15_buy-equip-storage-sell", {:character, 5})
    end
  end
end
