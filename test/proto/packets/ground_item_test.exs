defmodule Proto.Packets.GroundItemTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.{BriefinfoDropeditemCmd, BriefinfoItemonfieldCmd}
  alias Proto.Packets.{ItemBreakfailCmd, ItemBreaksuccessCmd, ItemDropAck, ItemDropReq}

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
end
