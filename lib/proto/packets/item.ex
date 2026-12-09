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

defmodule Proto.Packets.ItemUseReq do
  @moduledoc """
  0x3015 NC_ITEM_USE_REQ, client to server: use the item of a cell (Z04 §6.1). `slot` (official `invenslot`) is the
  slot in the box `box` (official `invenType`: 9 inventory, 8 equipment).
  """
  use Proto.Packet, opcode: 0x3015
  # official: invenslot
  field :slot, :u8
  # official: invenType
  field :box, :u8
end

defmodule Proto.Packets.ItemUseAck do
  @moduledoc """
  0x3016 NC_ITEM_USE_ACK, server to client: the answer to `0x3015` (Z04 §6.1). `error` is 0x700 for a use, else the
  refusal code; `item` (official `useditem`) the item ID of the cell, 0xFFFF before the cell was found; `box`
  (official `invenType`) the box of the request.
  """
  use Proto.Packet, opcode: 0x3016
  field :error, :u16
  # official: useditem
  field :item, :u16
  # official: invenType
  field :box, :u8
end

defmodule Proto.Packets.ItemUseabortCmd do
  @moduledoc "0x3019 NC_ITEM_USEABORT_CMD, empty, client to server: the client aborts an item use (Z04 §6.2)."
  use Proto.Packet, opcode: 0x3019
end

defmodule Proto.Packets.ItemUsecompleteCmd do
  @moduledoc "0x301A NC_ITEM_USECOMPLETE_CMD, empty, server to client: an item use is complete (Z04 §6.2)."
  use Proto.Packet, opcode: 0x301A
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
