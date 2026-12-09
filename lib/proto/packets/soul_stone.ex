defmodule Proto.Packets.SoulstoneHpBuyReq do
  @moduledoc "0x5001 NC_SOULSTONE_HP_BUY_REQ, client to server: buy `number` HP soul stones at the open soul stone merchant (Z04 §13, Z30 §3)."
  use Proto.Packet, opcode: 0x5001
  # official: number
  field :number, :u16
end

defmodule Proto.Packets.SoulstoneSpBuyReq do
  @moduledoc "0x5002 NC_SOULSTONE_SP_BUY_REQ, client to server: buy `number` SP soul stones at the open soul stone merchant (Z04 §13, Z30 §3)."
  use Proto.Packet, opcode: 0x5002
  # official: number
  field :number, :u16
end

defmodule Proto.Packets.SoulstoneHpBuyAck do
  @moduledoc "0x5003 NC_SOULSTONE_HP_BUY_ACK, server to client: the HP soul stones the character holds after a purchase (capture-validation §29.5)."
  use Proto.Packet, opcode: 0x5003
  # official: totalnumber
  field :total, :u16
end

defmodule Proto.Packets.SoulstoneSpBuyAck do
  @moduledoc "0x5004 NC_SOULSTONE_SP_BUY_ACK, server to client: the SP soul stones the character holds after a purchase (capture-validation §20.3)."
  use Proto.Packet, opcode: 0x5004
  # official: totalnumber
  field :total, :u16
end

defmodule Proto.Packets.SoulstoneBuyfailAck do
  @moduledoc """
  0x5005 NC_SOULSTONE_BUYFAIL_ACK, server to client: a refused soul stone purchase. `error` 0x741 no soul stone merchant
  open in range, 0x742 over the stock limit, 0x743 not enough cen (Z04 §13, Z30 §3).
  """
  use Proto.Packet, opcode: 0x5005
  # official: err
  field :error, :u16
end

defmodule Proto.Packets.SoulstoneUsefailAck do
  @moduledoc "0x5006 NC_SOULSTONE_USEFAIL_ACK, empty, server to client: a refused soul stone use (Z04 §13, Z30 §3)."
  use Proto.Packet, opcode: 0x5006
end

defmodule Proto.Packets.SoulstoneHpUseReq do
  @moduledoc "0x5007 NC_SOULSTONE_HP_USE_REQ, empty, client to server: use one HP soul stone (Z04 §13, Z30 §3)."
  use Proto.Packet, opcode: 0x5007
end

defmodule Proto.Packets.SoulstoneHpUsesucAck do
  @moduledoc "0x5008 NC_SOULSTONE_HP_USESUC_ACK, empty, server to client: an HP soul stone was used (capture-validation §20.3)."
  use Proto.Packet, opcode: 0x5008
end

defmodule Proto.Packets.SoulstoneSpUseReq do
  @moduledoc "0x5009 NC_SOULSTONE_SP_USE_REQ, empty, client to server: use one SP soul stone (Z04 §13, Z30 §3)."
  use Proto.Packet, opcode: 0x5009
end

defmodule Proto.Packets.SoulstoneSpUsesucAck do
  @moduledoc "0x500A NC_SOULSTONE_SP_USESUC_ACK, empty, server to client: an SP soul stone was used (capture-validation §20.3)."
  use Proto.Packet, opcode: 0x500A
end

defmodule Proto.Packets.SoulstoneHpSomeoneuseCmd do
  @moduledoc "0x500B NC_SOULSTONE_HP_SOMEONEUSE_CMD, server to client: the player `player` (handle) used an HP soul stone; sent to the players in sight, not to the user (capture-validation §27.8)."
  use Proto.Packet, opcode: 0x500B
  # official: player
  field :player, :u16
end

defmodule Proto.Packets.SoulstoneSpSomeoneuseCmd do
  @moduledoc "0x500C NC_SOULSTONE_SP_SOMEONEUSE_CMD, server to client: the player `player` (handle) used an SP soul stone; sent to the players in sight, not to the user (capture-validation §27.8)."
  use Proto.Packet, opcode: 0x500C
  # official: player
  field :player, :u16
end
