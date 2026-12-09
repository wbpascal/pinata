defmodule Replay.Unbuilt.ItemPickReq do
  @moduledoc "Stand-in for 0x3009 NC_ITEM_PICK_REQ (issue 192), client to server: pick up the ground item."
  use Proto.Packet, opcode: 0x3009

  field :handle, :u16
end

defmodule Replay.Unbuilt.ItemSellItemInsertCmd do
  @moduledoc "Stand-in for 0x305C NC_ITEM_SELL_ITEM_INSERT_CMD (issue 198): a buy-back entry, always 105 bytes."
  use Proto.Packet, opcode: 0x305C

  field :handle, :u16
  field :item_id, :u16
  field :attr, {:bytes, 101}
end

defmodule Replay.Unbuilt.MenuOpenstorageCmd do
  @moduledoc """
  Stand-in for 0x3C08 NC_MENU_OPENSTORAGE_CMD (issue 200): the head of a storage page; the items and the stray byte
  follow.
  """
  use Proto.Packet, opcode: 0x3C08

  field :cen, :u64
  field :pages, :u8
  field :page, :u8
  field :open_type, :u8
  field :count, :u8
end

defmodule Replay.Unbuilt do
  @moduledoc """
  Stand-in packet modules for packets the harness masks or maps before their issue defines them in `lib/proto/`.
  The issue that defines a packet replaces the stand-in in `Replay.Masks` and deletes it here; a test of
  `test/replay/harness_test.exs` fails while a stand-in and a registered packet share an opcode.
  """

  alias Replay.Unbuilt.ItemPickReq
  alias Replay.Unbuilt.ItemSellItemInsertCmd
  alias Replay.Unbuilt.MenuOpenstorageCmd

  @doc "All stand-in modules."
  @spec all() :: [module()]
  def all, do: [ItemPickReq, ItemSellItemInsertCmd, MenuOpenstorageCmd]
end
