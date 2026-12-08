defmodule Proto.ItemAttrTest do
  use ExUnit.Case, async: true

  import Bitwise

  alias Proto.Packets.ItemAttr
  alias Replay.Items
  alias Replay.Transcript

  @transcripts Path.expand("../replay/transcripts", __DIR__)

  @sizes %{
    bytelot: 1,
    wordlot: 2,
    dwrdlot: 4,
    questitem: 2,
    amulet: 38,
    weapon: 65,
    armor: 13,
    shield: 13,
    boot: 13,
    furniture: 36,
    decoration: 8,
    skillscroll: 1,
    recallscroll: 1,
    binditem: 1,
    upsource: 1,
    itemchest: 1,
    wtlicence: 1,
    kq: 0,
    houseskin: 4,
    upred: 1,
    upblue: 1,
    kqstep: 2,
    feed: 1,
    riding: 19,
    amount: 4,
    upgold: 1,
    cosweapon: 4,
    actionitem: 4,
    gbcoin: 1,
    capsule: 12,
    closedcard: 9,
    opencard: 5,
    money: 0,
    noeffect: 1,
    enchant: 1,
    activeskill: 2,
    pup: 26,
    cosshield: 4,
    bracelet: 13
  }

  defp class(item_id) do
    {:ok, %{class: class}} = GameData.fetch(GameData.ItemInfo, item_id)
    class
  end

  defp hex(text), do: Base.decode16!(String.replace(text, " ", ""), case: :lower)

  defp records do
    for path <- Path.wildcard(Path.join(@transcripts, "*.txt")),
        %{dir: :server, opcode: opcode, payload: payload} <- Transcript.read!(path).packets,
        opcode in [0x1047, 0x3C08],
        {count, rest} =
          (case {opcode, payload} do
             {0x1047, <<count, _box, _flag, rest::binary>>} -> {count, rest}
             {0x3C08, <<_head::binary-size(11), count, rest::binary>>} -> {count, rest}
           end),
        record <- elem(Items.records(rest, count), 0),
        do: record
  end

  test "every item record of the transcripts decodes and encodes byte-exactly" do
    records = records()

    for r <- records do
      class = class(r.item_id)
      assert {:ok, attr} = ItemAttr.decode(class, r.attr), "item #{r.item_id}: #{Base.encode16(r.attr)}"
      assert {:ok, encoded} = ItemAttr.encode(attr)
      assert encoded == Items.without_stale(r.item_id, r.attr), "item #{r.item_id}"
      assert byte_size(encoded) == Items.attr_size(r.item_id, r.attr)
      assert ItemAttr.from_stored(class, ItemAttr.to_stored(attr)) == {:ok, attr}, "item #{r.item_id}"
    end

    assert length(records) == 793
  end

  test "the default of every class: its wire size, its round trip, no stored attributes" do
    assert Enum.sort(ItemAttr.classes()) == Enum.sort(Map.keys(@sizes))

    for {class, size} <- @sizes do
      default = ItemAttr.default(class)
      assert {:ok, encoded} = ItemAttr.encode(default)
      assert byte_size(encoded) == size, inspect(class)
      assert ItemAttr.decode(class, encoded) == {:ok, default}
      assert ItemAttr.to_stored(default).attributes == %{}
      assert ItemAttr.from_stored(class, ItemAttr.to_stored(default)) == {:ok, default}
    end
  end

  test "the sizes agree with the size table for every class with an ItemInfo row" do
    ids = Map.new(GameData.all(GameData.ItemInfo), &{&1.class, &1.id})

    for {class, id} <- ids do
      assert {:ok, encoded} = ItemAttr.encode(ItemAttr.default(class))
      assert Items.attr_size(id, encoded) == byte_size(encoded), inspect(class)
    end

    options = [options: [{1, 5}, {4, 5}, {2, 1}]]

    variants = [
      {:weapon, struct!(ItemAttr.default(:weapon), options)},
      {:armor, struct!(ItemAttr.default(:armor), options: [{1, 2}, {3, 4}])},
      {:amulet, struct!(ItemAttr.default(:amulet), options: [{1, 2}])},
      {:binditem, struct!(ItemAttr.default(:binditem), portals: [{1, 2, 3}, {4, 5, 6}])},
      {:itemchest, struct!(ItemAttr.default(:itemchest), contents: [1, 2, 3])}
    ]

    for {class, attr} <- variants, Map.has_key?(ids, class) do
      assert {:ok, encoded} = ItemAttr.encode(attr)
      assert Items.attr_size(ids[class], encoded) == byte_size(encoded), inspect(class)
      assert ItemAttr.decode(class, encoded) == {:ok, attr}
    end
  end

  test "end times, options, wrong sizes and wrong values" do
    decode = fn bytes -> ItemAttr.decode(:houseskin, bytes) end
    assert {:ok, %{end_time: ~N[2020-01-01 00:00:00]}} = decode.(<<0x14, 0x21, 0, 0>>)
    assert {:ok, %{end_time: ~N[2026-11-14 12:21:00]}} = decode.(<<0x1A, 0xCB, 0x61, 0x2A>>)
    assert {:ok, %{end_time: :never}} = decode.(<<0xFF, 0xEC, 0xBB, 0x76>>)
    assert {:ok, %{end_time: :not_started}} = decode.(<<0::32>>)
    # month 0
    assert decode.(<<0x14, 0x00, 0, 0>>) == :error

    for t <- [~N[2020-01-01 00:00:00], ~N[2026-11-14 12:21:00]] do
      attr = struct!(ItemAttr.default(:houseskin), end_time: t)
      assert {:ok, bytes} = ItemAttr.encode(attr)
      assert ItemAttr.decode(:houseskin, bytes) == {:ok, attr}
    end

    assert {:ok, %{option_flag: 1, options: [{1, 5}, {4, 5}, {2, 1}]}} =
             ItemAttr.decode(:armor, <<0::24, 0::32, 0::32, 0, 0x07, 1, 5, 0, 4, 5, 0, 2, 1, 0>>)

    assert ItemAttr.decode(:weapon, <<0>>) == :error
    assert ItemAttr.decode(:kq, <<0>>) == :error
    assert ItemAttr.decode(:decoration, <<0::32, 2::little-32>>) == :error
    assert {:ok, %{bound: true}} = ItemAttr.decode(:decoration, <<0::32, 1::little-32>>)

    stored = ItemAttr.to_stored(ItemAttr.default(:weapon))
    assert ItemAttr.from_stored(:weapon, %{stored | attributes: %{"unknown" => 1}}) == :error
    assert ItemAttr.from_stored(:weapon, %{stored | attributes: %{"options" => [[1]]}}) == :error
    assert ItemAttr.from_stored(:weapon, %{stored | attributes: %{"bound" => 1}}) == :error
    assert ItemAttr.from_stored(:bytelot, %{stored | attributes: %{"end_time" => "never"}}) == :error

    assert {:ok, <<250, 0, _::binary>>} = ItemAttr.item(250, ItemAttr.default(:weapon))
  end

  test "a lot at the largest value its field holds encodes; one above it is refused, never cut" do
    for {class, bits} <- [bytelot: 8, wordlot: 16, dwrdlot: 32] do
      max = (1 <<< bits) - 1
      assert ItemAttr.max_wire_lot(class) == {:ok, max}
      at_limit = struct!(ItemAttr.default(class), lot: max)
      assert {:ok, <<^max::little-size(^bits)>> = encoded} = ItemAttr.encode(at_limit)
      assert ItemAttr.decode(class, encoded) == {:ok, at_limit}

      above = struct!(ItemAttr.default(class), lot: max + 1)
      assert ItemAttr.encode(above) == {:error, :out_of_range}
      assert ItemAttr.item(250, above) == {:error, :out_of_range}
    end

    assert ItemAttr.max_wire_lot(:weapon) == :error
    assert ItemAttr.encode(struct!(ItemAttr.default(:weapon), upgrade: 256)) == {:error, :out_of_range}
  end

  describe "the stored form" do
    test "a fresh weapon (ShortSword) stores nothing" do
      assert ItemAttr.to_stored(ItemAttr.default(:weapon)) == %{lot: 1, upgrade: 0, end_time: nil, attributes: %{}}
    end

    test "weapon 13503 of the captures" do
      assert {:ok, bytes} = ItemAttr.encode(ItemAttr.default(:weapon))
      bytes = binary_part(bytes, 0, byte_size(bytes) - 1) <> hex("07 010500 040500 020100")
      assert {:ok, attr} = ItemAttr.decode(:weapon, bytes)

      assert ItemAttr.to_stored(attr) == %{
               lot: 1,
               upgrade: 0,
               end_time: nil,
               attributes: %{"option_flag" => 1, "options" => [[1, 5], [4, 5], [2, 1]]}
             }
    end

    test "the mushroom house and mount 38043 never end" do
      assert {:ok, house} = ItemAttr.decode(:houseskin, hex("ffecbb76"))
      assert ItemAttr.to_stored(house).attributes == %{"end_time" => "never"}

      assert {:ok, mount} = ItemAttr.decode(:riding, hex("ee02 ffecbb76 0000 00000000 00000000 00 0000"))

      assert ItemAttr.to_stored(mount) == %{
               lot: 1,
               upgrade: 0,
               end_time: nil,
               attributes: %{"hungry_point" => 750, "end_time" => "never"}
             }

      assert ItemAttr.from_stored(:riding, ItemAttr.to_stored(mount)) == {:ok, mount}
    end

    test "the expired boots" do
      assert {:ok, boots} = ItemAttr.decode(:boot, hex("000000 00000000 14210000 00 01"))

      assert ItemAttr.to_stored(boots) == %{
               lot: 1,
               upgrade: 0,
               end_time: ~N[2020-01-01 00:00:00],
               attributes: %{"option_flag" => 1}
             }
    end

    test "a lot, an upgrade and texts" do
      assert %{lot: 7, attributes: %{}} = ItemAttr.to_stored(struct!(ItemAttr.default(:bytelot), lot: 7))
      assert %{lot: 1} = ItemAttr.to_stored(struct!(ItemAttr.default(:bytelot), lot: 0))
      weapon = struct!(ItemAttr.default(:weapon), upgrade: 9, user_title: "Hero")
      assert %{upgrade: 9, attributes: %{"user_title" => "4865726f"}} = stored = ItemAttr.to_stored(weapon)
      assert ItemAttr.from_stored(:weapon, stored) == {:ok, weapon}
    end
  end
end
