defmodule Proto.Packets.ItemCellchangeCmd do
  @moduledoc """
  0x3001 NC_ITEM_CELLCHANGE_CMD, server to client: the new content of one item cell. `exchange` and `location` are
  locations (`box <<< 10 ||| slot`): `location` the changed cell, `exchange` the other cell of the change. `item` is
  `<<item_id::little-16, attr::binary>>` (`Proto.Packets.ItemAttr.item/2`), or `<<0xFFFF::little-16>>` for an emptied
  cell.
  """
  use Proto.Packet, opcode: 0x3001
  field :exchange, :u16
  field :location, :u16
  field :item, :rest
end

defmodule Proto.Packets.ItemEquipchangeCmd do
  @moduledoc """
  0x3002 NC_ITEM_EQUIPCHANGE_CMD, server to client: the new content of one equipment slot. `exchange` is the location
  (`box <<< 10 ||| slot`) of the other cell of the change, `location` the equipment slot (`ItemEquipEnum`). `item` is
  `<<item_id::little-16, attr::binary>>` (`Proto.Packets.ItemAttr.item/2`), or `<<0xFFFF::little-16>>` for an emptied
  slot.
  """
  use Proto.Packet, opcode: 0x3002
  field :exchange, :u16
  field :location, :u8
  field :item, :rest
end

defmodule Proto.Packets.ItemBuyReq do
  @moduledoc "0x3003 NC_ITEM_BUY_REQ, client to server: buy a lot of an item from the open merchant (`Zone.ShopTrade`)."
  use Proto.Packet, opcode: 0x3003
  # official: itemid
  field :item_id, :u16
  # official: lot
  field :lot, :u32
end

defmodule Proto.Packets.ItemBuyAck do
  @moduledoc """
  0x3004 NC_ITEM_BUY_ACK, server to client: the answer to `0x3003`. Codes: `0x201` bought; `0x203` no open merchant
  in range, not on its list, not sold for cen, too expensive or not created; `0x204` wrong mode; `0x206` the database
  failed; `0x20A` inventory full; `0x20D` a second bind item; `0x211` level below `BuyDemandLv`. The 2016 client
  shows no text for `0x203`, `0x204` and `0x206` (Z04-B6).
  """
  use Proto.Packet, opcode: 0x3004
  # official: code
  field :code, :u16
end

defmodule Proto.Packets.ItemSellAck do
  @moduledoc """
  0x3005 NC_ITEM_SELL_ACK, server to client: the answer to `0x3006`. Codes: `0x381` sold; `0x382` wrong mode or no
  open merchant in range; `0x383` cannot be sold; `0x384` wrong slot; `0x385` lot above `MaxLot`; `0x38F` the belong
  row forbids the sale.
  """
  use Proto.Packet, opcode: 0x3005
  # official: code
  field :code, :u16
end

defmodule Proto.Packets.ItemSellReq do
  @moduledoc "0x3006 NC_ITEM_SELL_REQ, client to server: sell a lot of the instance in an inventory slot (box 9) to the open merchant."
  use Proto.Packet, opcode: 0x3006
  # official: slot
  field :slot, :u8
  # official: lot
  field :lot, :u32
end
