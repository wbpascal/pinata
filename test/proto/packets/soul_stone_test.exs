defmodule Proto.Packets.SoulStoneTest do
  use ExUnit.Case, async: true

  alias Proto.Packets.{CharCenchangeCmd, ItemBuyAck, MenuShopopensoulstoneCmd}
  alias Proto.Packets.{SoulstoneBuyfailAck, SoulstoneHpBuyAck, SoulstoneHpBuyReq, SoulstoneHpSomeoneuseCmd}
  alias Proto.Packets.{SoulstoneHpUseReq, SoulstoneHpUsesucAck, SoulstoneSpUseReq, SoulstoneSpUsesucAck}
  alias Proto.Packets.SoulstoneUsefailAck

  # transcript 21 (26_11_15_21_items-drop-split-storage-use-shop) line 3829: the window of a level 33 Cleric
  @window Base.decode16!("bb01000064000000370000004e0200007200000025000000", case: :lower)

  test "a captured purchase request decodes" do
    assert {:ok, %SoulstoneHpBuyReq{number: 3}} = SoulstoneHpBuyReq.decode(Base.decode16!("0300"))
  end

  test "captured server payloads encode" do
    window = %MenuShopopensoulstoneCmd{
      hp_recover: 443,
      hp_max: 100,
      hp_price: 55,
      sp_recover: 590,
      sp_max: 114,
      sp_price: 37
    }

    assert MenuShopopensoulstoneCmd.encode(window) == @window
    assert CharCenchangeCmd.encode(%CharCenchangeCmd{cen: 100_920}) == Base.decode16!("388A010000000000")
    assert SoulstoneHpBuyAck.encode(%SoulstoneHpBuyAck{total: 16}) == Base.decode16!("1000")
    assert ItemBuyAck.encode(%ItemBuyAck{code: 0x201}) == Base.decode16!("0102")
    assert SoulstoneHpSomeoneuseCmd.encode(%SoulstoneHpSomeoneuseCmd{player: 0x1F43}) == Base.decode16!("431F")
    assert SoulstoneBuyfailAck.encode(%SoulstoneBuyfailAck{error: 0x741}) == Base.decode16!("4107")
  end

  test "the empty packets" do
    for module <- [SoulstoneUsefailAck, SoulstoneHpUsesucAck, SoulstoneSpUsesucAck] do
      assert module.encode(struct!(module, [])) == <<>>
    end

    assert {:ok, %SoulstoneHpUseReq{}} = SoulstoneHpUseReq.decode(<<>>)
    assert {:ok, %SoulstoneSpUseReq{}} = SoulstoneSpUseReq.decode(<<>>)
  end
end
