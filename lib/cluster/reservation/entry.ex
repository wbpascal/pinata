defmodule Cluster.Reservation.Entry do
  @moduledoc """
  The map-login entry: what a Zone connection gets when it redeems the map-login ticket
  (`Cluster.Sessions.redeem/2`). Built only by `Cluster.Reservation.entry/3`, from the reservation and the world and
  account of the session. `x`, `y` and `player` are `:none` at a first entry (the Zone loads the character).
  """

  @enforce_keys [:kind, :world_no, :user_no, :character_id, :name, :map]
  defstruct [:kind, :world_no, :user_no, :character_id, :name, :map, x: :none, y: :none, player: :none]

  @type t ::
          %__MODULE__{
            kind: :first_entry,
            world_no: Cluster.Registry.world_id(),
            user_no: pos_integer(),
            character_id: pos_integer(),
            name: binary(),
            map: String.t(),
            x: :none,
            y: :none,
            player: :none
          }
          | %__MODULE__{
              kind: :map_change,
              world_no: Cluster.Registry.world_id(),
              user_no: pos_integer(),
              character_id: pos_integer(),
              name: binary(),
              map: String.t(),
              x: non_neg_integer(),
              y: non_neg_integer(),
              player: struct()
            }
end
