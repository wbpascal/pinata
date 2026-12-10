defmodule Proto.Packets.ItemTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.{
    CharCenchangeCmd,
    ItemAutoArrangeInvenAck,
    ItemAutoArrangeInvenReq,
    ItemBuyAck,
    ItemBuyReq,
    ItemSellAck,
    ItemSellReq,
    ItemUseabortCmd,
    ItemUseAck,
    ItemUsecompleteCmd,
    ItemUseReq
  }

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

  # 26_11_15_21_items-drop-split-storage-use-shop, file lines 864 and 865 (capture-validation §19.6)
  test "the captured item use request and its full-HP answer" do
    assert {:ok, %ItemUseReq{slot: 0, box: 9}} = ItemUseReq.decode(<<0x00, 0x09>>)
    assert ItemUseReq.encode(%ItemUseReq{slot: 0, box: 9}) == <<0x00, 0x09>>

    ack = %ItemUseAck{error: 0x713, item: 3500, box: 9}
    assert ItemUseAck.encode(ack) == Base.decode16!("1307ac0d09", case: :lower)
    assert {:ok, ^ack} = ItemUseAck.decode(Base.decode16!("1307ac0d09", case: :lower))
  end

  test "the abort and the completion are empty" do
    assert {:ok, %ItemUseabortCmd{}} = ItemUseabortCmd.decode(<<>>)
    assert ItemUseabortCmd.encode(%ItemUseabortCmd{}) == <<>>
    assert {:ok, %ItemUsecompleteCmd{}} = ItemUsecompleteCmd.decode(<<>>)
    assert ItemUsecompleteCmd.encode(%ItemUsecompleteCmd{}) == <<>>
  end

  # 26_12_04_53_items-bound-storage-arrange-equip-briefs, file lines 732 and 850 (capture-validation §30.2, §30.3)
  test "the auto-arrange request is empty and its answers encode as captured" do
    assert Proto.decode(<<0x4A, 0x30>>) == {:ok, %ItemAutoArrangeInvenReq{}}
    assert ItemAutoArrangeInvenReq.encode(%ItemAutoArrangeInvenReq{}) == <<>>
    assert Proto.encode(%ItemAutoArrangeInvenAck{error: 0x30A8}) == <<0x4B, 0x30, 0xA8, 0x30>>
    assert Proto.encode(%ItemAutoArrangeInvenAck{error: 0x30A9}) == <<0x4B, 0x30, 0xA9, 0x30>>
  end
end
