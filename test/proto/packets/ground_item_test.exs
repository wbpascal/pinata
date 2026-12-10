defmodule Proto.Packets.GroundItemTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.{BriefinfoDropeditemCmd, BriefinfoItemonfieldCmd}
  alias Proto.Packets.{ItemBreakfailCmd, ItemBreaksuccessCmd, ItemDropAck, ItemDropReq}
  alias Proto.Packets.{ItemPickAck, ItemPickReq, ItemSomeonepickCmd}

  # test/replay/transcripts: scenario items-drop-split-storage-use-shop and items-bound-storage-arrange-equip-briefs
  @drop_req Base.decode16!("0424010000004c1c0000fa220000", case: :lower)
  @dropped Base.decode16!("05290000461c0000f8220000471f08", case: :lower)
  @on_field Base.decode16!("0105290000461c0000f8220000471f08", case: :lower)

  @item %BriefinfoDropeditemCmd{handle: 10_501, item_id: 0, x: 7238, y: 8952, drop_mob_handle: 8007, attr: 8}

  test "the captured drop request decodes" do
    assert ItemDropReq.decode(@drop_req) == {:ok, %ItemDropReq{slot: 0x2404, lot: 1, x: 7244, y: 8954}}
    assert ItemDropReq.encode(%ItemDropReq{slot: 0x2404, lot: 1, x: 7244, y: 8954}) == @drop_req
  end

  test "the captured answers encode" do
    assert ItemDropAck.encode(%ItemDropAck{error: 0x301}) == <<0x01, 0x03>>
    assert ItemDropAck.encode(%ItemDropAck{error: 0x303}) == <<0x03, 0x03>>
    assert ItemBreakfailCmd.encode(%ItemBreakfailCmd{error: 0x1829}) == <<0x29, 0x18>>
    assert ItemBreaksuccessCmd.encode(%ItemBreaksuccessCmd{}) == <<>>
    assert ItemDropAck.decode(<<0x03, 0x03>>) == {:ok, %ItemDropAck{error: 0x303}}
  end

  test "the captured ground item packets encode and decode" do
    assert BriefinfoDropeditemCmd.encode(@item) == @dropped
    assert BriefinfoDropeditemCmd.decode(@dropped) == {:ok, @item}
    assert BriefinfoItemonfieldCmd.encode(%BriefinfoItemonfieldCmd{items: [@item]}) == @on_field
    assert BriefinfoItemonfieldCmd.decode(@on_field) == {:ok, %BriefinfoItemonfieldCmd{items: [@item]}}
  end

  test "the captured pick-up packets encode and decode" do
    req = Base.decode16!("0529", case: :lower)
    assert ItemPickReq.decode(req) == {:ok, %ItemPickReq{handle: 10_501}}
    assert ItemPickReq.encode(%ItemPickReq{handle: 10_501}) == req

    acks = [
      {"0000010000004103ffff", %ItemPickAck{item_id: 0, lot: 1, error: 0x341, handle: 0xFFFF}},
      {"ac0d030000004103ffff", %ItemPickAck{item_id: 3500, lot: 3, error: 0x341, handle: 0xFFFF}},
      {"ffff000000004503ffff", %ItemPickAck{item_id: 0xFFFF, lot: 0, error: 0x345, handle: 0xFFFF}}
    ]

    for {hex, packet} <- acks do
      bytes = Base.decode16!(hex, case: :lower)
      assert ItemPickAck.decode(bytes) == {:ok, packet}
      assert ItemPickAck.encode(packet) == bytes
    end

    cmd = Base.decode16!("5465737432000000000000000000000000000000ac0d03000000", case: :lower)
    packet = %ItemSomeonepickCmd{picker: "Test2", item_id: 3500, lot: 3}
    assert ItemSomeonepickCmd.decode(cmd) == {:ok, packet}
    assert ItemSomeonepickCmd.encode(packet) == cmd
  end
end
