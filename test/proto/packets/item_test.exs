defmodule Proto.Packets.ItemTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.{
    ItemAccountStorageCloseCmd,
    MenuOpenstorageCmd,
    CharCenchangeCmd,
    ItemAutoArrangeInvenAck,
    ItemAutoArrangeInvenReq,
    ItemBuyAck,
    ItemBuyReq,
    ItemDepositAck,
    ItemDepositReq,
    ItemRepurchaseAck,
    ItemRepurchaseReq,
    ItemSellAck,
    ItemSellItemDeleteCmd,
    ItemSellItemInsertCmd,
    ItemSellItemListCmd,
    ItemSellReq,
    ItemWithdrawAck,
    ItemWithdrawReq,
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

  # 26_11_16_46_items-merge-buyback-refusals: the deposit of 1000 cen (file lines 198 to 200) and the withdrawal
  # (841 to 843); the account storage opening (0x3C08, a page without items)
  test "the account storage packets round trip as captured" do
    assert {:ok, %ItemDepositReq{cen: 1000}} = Proto.decode(Base.decode16!("1C30E803000000000000"))
    assert {:ok, %ItemWithdrawReq{cen: 1000}} = Proto.decode(Base.decode16!("1E30E803000000000000"))
    assert Proto.encode(%ItemDepositAck{cen: 1000, error: 0xF80}) == Base.decode16!("1D30E803000000000000800F")
    assert Proto.encode(%ItemWithdrawAck{cen: 0, error: 0xF80}) == Base.decode16!("1F300000000000000000800F")

    assert Proto.encode(%MenuOpenstorageCmd{cen: 1000, pages: 0x10, page: 1, open_type: 0, count: 0, items: <<0>>}) ==
             Base.decode16!("083CE8030000000000001001000000")

    assert {:ok, %MenuOpenstorageCmd{cen: 1000, pages: 0x10, page: 1, open_type: 0, count: 0, items: <<0>>}} =
             Proto.decode(Base.decode16!("083CE8030000000000001001000000"))

    assert {:ok, %ItemAccountStorageCloseCmd{}} = Proto.decode(<<0x4D, 0x30>>)
  end

  test "a request of the wrong size is :bad_size, a refusal has the full layout" do
    assert {:error, :bad_size} = Proto.decode(Base.decode16!("1C30E8030000000000"))
    assert byte_size(Proto.encode(%ItemDepositAck{cen: 7, error: 0xF82})) == 12
  end

  describe "the buy-back packets" do
    test "0x3059 decodes, a wrong size is :bad_size" do
      assert Proto.decode(<<0x59, 0x30, 1, 0>>) == {:ok, %ItemRepurchaseReq{handle: 1}}
      assert Proto.decode(<<0x59, 0x30, 1>>) == {:error, :bad_size}
      assert Proto.decode(<<0x59, 0x30, 1, 0, 0>>) == {:error, :bad_size}
    end

    test "0x305A, 0x305D encode" do
      assert Proto.encode(%ItemRepurchaseAck{error: 0x3668}) == <<0x5A, 0x30, 0x68, 0x36>>
      assert Proto.encode(%ItemSellItemDeleteCmd{handle: 1}) == <<0x5D, 0x30, 1, 0>>
    end

    test "0x305C is 105 payload bytes: the handle, the item, the attribute and zeros" do
      attr = <<3>> <> <<0::800>>
      bytes = Proto.encode(%ItemSellItemInsertCmd{handle: 7, item_id: 3500, attr: attr})
      assert <<0x5C, 0x30, payload::binary>> = bytes
      assert byte_size(payload) == 105
      assert <<7, 0, 0xAC, 0x0D, 3, tail::binary>> = payload
      assert tail == <<0::800>>
      assert Proto.decode(bytes) == {:ok, %ItemSellItemInsertCmd{handle: 7, item_id: 3500, attr: attr}}
    end

    test "0x305B holds the count and the elements" do
      one = <<5, 0, 0, 0xAC, 0x0D, 3>>
      two = <<6, 1, 0, 0x10, 0x00, 1, 2>>

      assert Proto.encode(%ItemSellItemListCmd{count: 2, items: one <> two}) == <<0x5B, 0x30, 2>> <> one <> two
    end
  end

  # 26_12_04_53_items-bound-storage-arrange-equip-briefs, file lines 732 and 850 (capture-validation §30.2, §30.3)
  test "the auto-arrange request is empty and its answers encode as captured" do
    assert Proto.decode(<<0x4A, 0x30>>) == {:ok, %ItemAutoArrangeInvenReq{}}
    assert ItemAutoArrangeInvenReq.encode(%ItemAutoArrangeInvenReq{}) == <<>>
    assert Proto.encode(%ItemAutoArrangeInvenAck{error: 0x30A8}) == <<0x4B, 0x30, 0xA8, 0x30>>
    assert Proto.encode(%ItemAutoArrangeInvenAck{error: 0x30A9}) == <<0x4B, 0x30, 0xA9, 0x30>>
  end
end
