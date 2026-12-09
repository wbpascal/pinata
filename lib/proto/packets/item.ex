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

defmodule Proto.Packets.ItemDepositReq do
  @moduledoc """
  0x301C NC_ITEM_DEPOSIT_REQ, client to server: deposit `cen` into the account storage. The server clamps the amount
  to what the character has and to the room of the storage (`Zone.Storage`).
  """
  use Proto.Packet, opcode: 0x301C
  field :cen, :u64
end

defmodule Proto.Packets.ItemDepositAck do
  @moduledoc """
  0x301D NC_ITEM_DEPOSIT_ACK, server to client: the answer to `0x301C`. `cen` is the balance of the account storage,
  `error` the code: `0xF80` done, `0xF82` the storage is not open or the NPC is out of range, `0xF83` nothing to
  move, `0xF88` database failure. Z04-B8 fixed: a refusal has the full layout (the original sends a short packet).
  """
  use Proto.Packet, opcode: 0x301D
  field :cen, :u64
  field :error, :u16
end

defmodule Proto.Packets.ItemWithdrawReq do
  @moduledoc "0x301E NC_ITEM_WITHDRAW_REQ, client to server: withdraw `cen` from the account storage."
  use Proto.Packet, opcode: 0x301E
  field :cen, :u64
end

defmodule Proto.Packets.ItemWithdrawAck do
  @moduledoc """
  0x301F NC_ITEM_WITHDRAW_ACK, server to client: the answer to `0x301E`; the layout and the codes of
  `Proto.Packets.ItemDepositAck`. Z04-B8 fixed: a refusal has the full layout.
  """
  use Proto.Packet, opcode: 0x301F
  field :cen, :u64
  field :error, :u16
end

defmodule Proto.Packets.ItemAccountStorageCloseCmd do
  @moduledoc """
  0x304D NC_ITEM_ACCOUNTSTORAGECLOSE_CMD, client to server, without fields: the client sends it with `0x200B` at
  every close. The server accepts it and does nothing: the open NPC is the state of the storage.
  """
  use Proto.Packet, opcode: 0x304D
end
