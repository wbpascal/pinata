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

defmodule Proto.Packets.ItemDropReq do
  @moduledoc """
  0x3007 NC_ITEM_DROP_REQ, client to server: drop the item of one cell. `slot` is a location (`box <<< 10 |||
  slot`), `lot` the count the client wants to drop; `x` and `y` (official `loc`) are the point the client asks for
  and are ignored: the server picks the spot.
  """
  use Proto.Packet, opcode: 0x3007
  field :slot, :u16
  field :lot, :u32
  # official: loc.x
  field :x, :u32
  # official: loc.y
  field :y, :u32
end

defmodule Proto.Packets.ItemDropAck do
  @moduledoc "0x3008 NC_ITEM_DROP_ACK, server to client: the answer to `0x3007`; 0x301 is success, else an error code."
  use Proto.Packet, opcode: 0x3008
  field :error, :u16
end

defmodule Proto.Packets.ItemBreaksuccessCmd do
  @moduledoc "0x3024 NC_ITEM_BREAKSUCCESS_CMD, server to client: the item was destroyed."
  use Proto.Packet, opcode: 0x3024
end

defmodule Proto.Packets.ItemBreakfailCmd do
  @moduledoc """
  0x3025 NC_ITEM_BREAKFAIL_CMD, server to client: a drop or destroy menu was cancelled or failed; the original sends
  0x1829 for every Cancel of an item menu.
  """
  use Proto.Packet, opcode: 0x3025
  # official: err
  field :error, :u16
end
