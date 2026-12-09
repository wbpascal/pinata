defmodule Proto.Packets.ServerMenu do
  @moduledoc "SERVERMENU (0x21 bytes, nested in 0x3C01): one entry of a server menu, the answer byte and its text."
  use Proto.Packet
  # official: reply
  field :reply, :u8
  # official: string
  field :string, {:char, 32}
end

defmodule Proto.Packets.MenuServermenuReq do
  @moduledoc """
  0x3C01 NC_MENU_SERVERMENU_REQ, server to client: a menu with a title and entries; the client answers the chosen
  entry with `0x3C02` and closes the menu when the player walks farther than `limit_range` from `npcPosition`.
  """
  use Proto.Packet, opcode: 0x3C01
  # official: title
  field :title, {:char, 128}
  # official: priority
  field :priority, :u8
  # official: npcHandle
  field :npc_handle, :u16
  # official: npcPosition.x
  field :x, :u32
  # official: npcPosition.y
  field :y, :u32
  # official: limitRange
  field :limit_range, :u16
  # official: menunum, menu
  array :menus, Proto.Packets.ServerMenu, count: :u8
end

defmodule Proto.Packets.MenuServermenuAck do
  @moduledoc "0x3C02 NC_MENU_SERVERMENU_ACK, client to server: the answer byte of the chosen server menu entry."
  use Proto.Packet, opcode: 0x3C02
  # official: reply
  field :reply, :u8
end

defmodule Proto.Packets.MenuShopopensoulstoneCmd do
  @moduledoc """
  0x3C05 NC_MENU_SHOPOPENSOULSTONE_CMD, server to client: the soul stone window of a `Merchant SoulStone`, with heal,
  stock limit and price of one HP and one SP soul stone for the character's class and level (Z04 §13, Z02 §6.5,
  capture-validation §20.3, §29.5).
  """
  use Proto.Packet, opcode: 0x3C05
  # official: hp.recover
  field :hp_recover, :u32
  # official: hp.maxnum
  field :hp_max, :u32
  # official: hp.price
  field :hp_price, :u32
  # official: sp.recover
  field :sp_recover, :u32
  # official: sp.maxnum
  field :sp_max, :u32
  # official: sp.price
  field :sp_price, :u32
end

defmodule Proto.Packets.MenuShopopentableWeaponCmd do
  @moduledoc """
  0x3C09 NC_MENU_SHOPOPENTABLE_WEAPON_CMD, server to client: the shop window of a `Merchant Weapon`. `items` holds
  `item_num` records `MENUITEM {u8 slot, u16 item}` (Z02 §6.5, capture-validation §8.1).
  """
  use Proto.Packet, opcode: 0x3C09
  # official: itemnum
  field :item_num, :u16
  # official: npc
  field :npc_handle, :u16
  # official: itemlist
  field :items, {:records, :item_num, 3}
end

defmodule Proto.Packets.MenuShopopentableSkillCmd do
  @moduledoc """
  0x3C0A NC_MENU_SHOPOPENTABLE_SKILL_CMD, server to client: the shop window of a `Merchant Skill`, the layout of
  `0x3C09`: `item_num` records `MENUITEM {u8 slot, u16 item}` (Z02 §6.5; in no capture).
  """
  use Proto.Packet, opcode: 0x3C0A
  # official: itemnum
  field :item_num, :u16
  # official: npc
  field :npc_handle, :u16
  # official: itemlist
  field :items, {:records, :item_num, 3}
end

defmodule Proto.Packets.MenuShopopentableItemCmd do
  @moduledoc """
  0x3C0B NC_MENU_SHOPOPENTABLE_ITEM_CMD, server to client: the shop window of a `Merchant Item` or `WeaponTitle`.
  `items` holds `item_num` records `MENUITEM {u8 slot, u16 item}` (Z02 §6.5, capture-validation §8.1).
  """
  use Proto.Packet, opcode: 0x3C0B
  # official: itemnum
  field :item_num, :u16
  # official: npc
  field :npc_handle, :u16
  # official: itemlist
  field :items, {:records, :item_num, 3}
end

defmodule Proto.Packets.MenuOpenstorageCmd do
  @moduledoc """
  0x3C08 NC_MENU_OPENSTORAGE_CMD, server to client: one page of the account storage, sent four times (page 0 to 3)
  when the player opens it. `cen` is the storage balance, `pages` is always 0x10, `open_type` 0 is an NPC. `items`
  is the `count` item records (`Zone.Items.record/1`) followed by one byte 0: the original leaves it unwritten
  (P02-B17).
  """
  use Proto.Packet, opcode: 0x3C08
  field :cen, :u64
  field :pages, :u8
  field :page, :u8
  field :open_type, :u8
  field :count, :u8
  field :items, :rest
end
