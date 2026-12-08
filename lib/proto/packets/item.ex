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

defmodule Proto.Packets.ItemBuyAck do
  @moduledoc "0x3004 NC_ITEM_BUY_ACK, server to client: the outcome of a purchase, 0x201 bought, 0x206 the write failed (Z05 §2.4, capture-validation §29.5)."
  use Proto.Packet, opcode: 0x3004
  # official: ack
  field :code, :u16
end
