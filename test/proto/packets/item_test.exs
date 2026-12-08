defmodule Proto.Packets.ItemTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.{CharCenchangeCmd, ItemBuyAck, ItemBuyReq, ItemSellAck, ItemSellReq}

  # 26_11_15_buy-equip-storage-sell: the purchase of 751 (file lines 138, 139, 143) and the sale of slot 1
  test "the captured requests decode" do
    assert Proto.decode(<<0x03, 0x30, 0xEF, 0x02, 1, 0, 0, 0>>) == {:ok, %ItemBuyReq{item_id: 751, lot: 1}}
    assert Proto.decode(<<0x06, 0x30, 1, 1, 0, 0, 0>>) == {:ok, %ItemSellReq{slot: 1, lot: 1}}
  end

  test "a request of the wrong size is :bad_size" do
    assert Proto.decode(<<0x03, 0x30, 0xEF, 0x02, 1, 0, 0>>) == {:error, :bad_size}
    assert Proto.decode(<<0x06, 0x30, 1, 1, 0, 0>>) == {:error, :bad_size}
  end

  test "the answers encode as captured" do
    assert Proto.encode(%ItemBuyAck{code: 0x201}) == <<0x04, 0x30, 0x01, 0x02>>
    assert Proto.encode(%ItemBuyAck{code: 0x206}) == <<0x04, 0x30, 0x06, 0x02>>
    assert Proto.encode(%ItemSellAck{code: 0x381}) == <<0x05, 0x30, 0x81, 0x03>>
    assert Proto.encode(%CharCenchangeCmd{cen: 99_371}) == <<0x33, 0x10, 0x2B, 0x84, 0x01, 0, 0, 0, 0, 0>>
  end
end
