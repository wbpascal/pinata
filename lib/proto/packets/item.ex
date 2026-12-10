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

defmodule Proto.Packets.ItemPickReq do
  @moduledoc """
  0x3009 NC_ITEM_PICK_REQ, client to server: pick up the ground item with this object handle (`Zone.PickUp`).
  `handle` is client input: the server uses it only as a key of the map instance's objects.
  """
  use Proto.Packet, opcode: 0x3009
  # official: itemhandle
  field :handle, :u16
end

defmodule Proto.Packets.ItemPickAck do
  @moduledoc """
  0x300A NC_ITEM_PICK_ACK, server to client: the answer to `0x3009`. `error` `0x341` is success: `item_id` and `lot`
  name the picked item, `handle` is `0xFFFF`. A refusal has `item_id` `0xFFFF` and `lot` 0, with the code `0x342`
  (the player is not on the map), `0x343` (another dimension, or not a ground item), `0x344` (farther than 125
  units), `0x345` (no pick-up right), `0x346` (inventory full), `0x34A` (over the pick-up limit of a kingdom quest
  item) or `0x34B` (no such ground item; the only refusal that carries the requested handle, so that the client
  removes its stale drop).
  """
  use Proto.Packet, opcode: 0x300A
  # official: itemid
  field :item_id, :u16
  field :lot, :u32
  field :error, :u16
  # official: itemhandle
  field :handle, :u16
end

defmodule Proto.Packets.ItemSomeonepickCmd do
  @moduledoc """
  0x3014 NC_ITEM_SOMEONEPICK_CMD, server to client: another player in sight picked up an item (`picker` is its
  character name, `item_id` and `lot` the item).
  """
  use Proto.Packet, opcode: 0x3014
  # official: pickerID
  field :picker, {:char, 20}
  # official: itemID
  field :item_id, :u16
  # official: nItemLot
  field :lot, :u32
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

defmodule Proto.Packets.ItemEquipReq do
  @moduledoc """
  0x300F NC_ITEM_EQUIP_REQ, client to server: wear the item of inventory cell `slot` (box 9); the server chooses the
  equipment slot (`Zone.Equip`).
  """
  use Proto.Packet, opcode: 0x300F
  field :slot, :u8
end

defmodule Proto.Packets.ItemRingequipReq do
  @moduledoc """
  0x3010 NC_ITEM_RINGEQUIP_REQ, client to server: wear the ring of inventory cell `slot` (box 9) on the finger slot
  `equip` (15 or 16, the client's choice; `Zone.Equip`).
  """
  use Proto.Packet, opcode: 0x3010
  field :slot, :u8
  field :equip, :u8
end

defmodule Proto.Packets.ItemEquipAck do
  @moduledoc """
  0x3011 NC_ITEM_EQUIP_ACK, server to client: the answer to `0x300F` and `0x3010`, and the success answer of
  `0x3012` too (Z05-B2 kept); `0x281` is success.
  """
  use Proto.Packet, opcode: 0x3011
  field :error, :u16
end

defmodule Proto.Packets.ItemUnequipReq do
  @moduledoc """
  0x3012 NC_ITEM_UNEQUIP_REQ, client to server: take off the item of equipment slot `equip` (`slotequip` of the
  original) into the empty inventory cell `slot` (`slotinven`; `Zone.Equip`).
  """
  use Proto.Packet, opcode: 0x3012
  field :equip, :u8
  field :slot, :u8
end

defmodule Proto.Packets.ItemUnequipAck do
  @moduledoc """
  0x3013 NC_ITEM_UNEQUIP_ACK, server to client: the refusal of `0x3012`. The success code of the original (`0x2c1`)
  is never sent: a success answers `0x3011 {0x281}`.
  """
  use Proto.Packet, opcode: 0x3013
  field :error, :u16
end

defmodule Proto.Packets.ItemAutoArrangeInvenReq do
  @moduledoc "0x304A NC_ITEM_AUTO_ARRANGE_INVEN_REQ, empty, client to server: sort the inventory (`Zone.Arrange`)."
  use Proto.Packet, opcode: 0x304A
end

defmodule Proto.Packets.ItemAutoArrangeInvenAck do
  @moduledoc """
  0x304B NC_ITEM_AUTO_ARRANGE_INVEN_ACK, server to client: the answer to `0x304A`. `0x30A8` arranged (sent before
  the packets of the steps), `0x30A9` less than 5 s after the last request (the 2016 client has no text for it,
  Z31-B29), `0x30AA` dead, not in the world or a server menu open. `0x30AB` and `0x30AC` are never sent.
  """
  use Proto.Packet, opcode: 0x304B
  field :error, :u16
end

defmodule Proto.Packets.ItemRepurchaseReq do
  @moduledoc """
  0x3059 NC_ITEM_REPURCHASE_REQ, client to server: buy back the entry of the buy-back list with the handle
  (`Zone.BuyBack`).
  """
  use Proto.Packet, opcode: 0x3059
  # official: nHaldle
  field :handle, :u16
end

defmodule Proto.Packets.ItemRepurchaseAck do
  @moduledoc """
  0x305A NC_ITEM_REPURCHASE_ACK, server to client: the answer to `0x3059`. Codes: `0x3668` bought back; `0x3669`
  wrong mode, no open NPC or open merchant out of range; `0x366A` no entry with the handle or its item is unknown;
  `0x366B` level below `BuyDemandLv`; `0x366C` not enough cen; `0x366D` inventory full; `0x3671` the open NPC keeps
  no buy-back list.
  """
  use Proto.Packet, opcode: 0x305A
  # official: nError
  field :error, :u16
end

defmodule Proto.Packets.ItemSellItemListCmd do
  @moduledoc """
  0x305B NC_ITEM_SELL_ITEM_LIST_CMD, server to client: the buy-back list when an `Item` or `Weapon` shop opens.
  `count` (official `NumOfSellItem`) is the number of entries; `items` holds one element per entry:
  `<<4 + byte_size(attr), handle::little-16, item_id::little-16, attr::binary>>` (`nDataSize` counts the handle and
  the item ID too). The layout is read from the reconstruction (Z31 §4.2); no capture holds this packet.
  """
  use Proto.Packet, opcode: 0x305B
  # official: NumOfSellItem
  field :count, :u8
  field :items, :rest
end

defmodule Proto.Packets.ItemSellItemInsertCmd do
  @moduledoc """
  0x305C NC_ITEM_SELL_ITEM_INSERT_CMD, server to client: a new buy-back entry after a sale. The payload is always 105
  bytes: the handle, the item ID and the encoded attribute (`Proto.Packets.ItemAttr.encode/1`), then zeros up to 101
  bytes. The original sends the bytes behind the attribute as they were left in its shared send buffer (P02-B16:
  fixed, the rebuild sends zeros).
  """
  use Proto.Packet, opcode: 0x305C
  field :handle, :u16
  field :item_id, :u16
  field :attr, {:bytes, 101}
end

defmodule Proto.Packets.ItemSellItemDeleteCmd do
  @moduledoc """
  0x305D NC_ITEM_SELL_ITEM_DELETE_CMD, server to client: the buy-back entry with the handle is gone (bought back or
  pushed out of the list).
  """
  use Proto.Packet, opcode: 0x305D
  field :handle, :u16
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
