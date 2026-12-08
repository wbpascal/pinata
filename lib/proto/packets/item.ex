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

defmodule Proto.Packets.ItemRelocReq do
  @moduledoc """
  0x300B NC_ITEM_RELOC_REQ, client to server: move the item of cell `from` to cell `to` (both locations,
  `box <<< 10 ||| slot`); the server chooses a move, a merge, an exchange or a split-and-merge (`Zone.ItemMove`).
  """
  use Proto.Packet, opcode: 0x300B
  field :from, :u16
  field :to, :u16
end

defmodule Proto.Packets.ItemRelocAck do
  @moduledoc "0x300C NC_ITEM_RELOC_ACK, server to client: the answer to `0x300B`; `0x241` is success."
  use Proto.Packet, opcode: 0x300C
  field :error, :u16
end

defmodule Proto.Packets.ItemSplitReq do
  @moduledoc """
  0x300D NC_ITEM_SPLIT_REQ, client to server: split `lot` off the stack of cell `from` into the empty cell `to`
  (both locations, `box <<< 10 ||| slot`).
  """
  use Proto.Packet, opcode: 0x300D
  field :from, :u16
  field :to, :u16
  field :lot, :u32
end

defmodule Proto.Packets.ItemSplitAck do
  @moduledoc "0x300E NC_ITEM_SPLIT_ACK, server to client: the answer to `0x300D`; `0x441` is success."
  use Proto.Packet, opcode: 0x300E
  field :error, :u16
end
