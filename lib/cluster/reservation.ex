defmodule Cluster.Reservation do
  @moduledoc """
  The reservation of a map login (GLOSSARY: Reservation, Map-login ticket): what a WorldManager session holds for a
  character between character select or a map change and the `0x1801` of the new Zone connection. Kind
  `:first_entry` is made by the session at character select; kind `:map_change` is made by the old Zone connection,
  which parks its player struct in it (`Cluster.Sessions.reserve/2`). `node` is the Zone node that may redeem it.
  The session answers a redeem with `entry/3`. Flows: `docs/technical/flows/enter-world.md`,
  `docs/technical/flows/map-change.md`.
  """

  alias Cluster.Reservation.Entry

  @enforce_keys [:kind, :character_id, :name, :map, :node]
  defstruct [:kind, :character_id, :name, :map, :node, x: :none, y: :none, player: :none]

  @type t ::
          %__MODULE__{
            kind: :first_entry,
            character_id: pos_integer(),
            name: binary(),
            map: String.t(),
            node: node(),
            x: :none,
            y: :none,
            player: :none
          }
          | %__MODULE__{
              kind: :map_change,
              character_id: pos_integer(),
              name: binary(),
              map: String.t(),
              node: node(),
              x: non_neg_integer(),
              y: non_neg_integer(),
              player: struct()
            }

  @doc "The reservation of a first entry: the character, its stored map and the Zone node that runs the map."
  @spec first_entry(pos_integer(), binary(), String.t(), node()) :: t()
  def first_entry(character_id, name, map, node),
    do: %__MODULE__{kind: :first_entry, character_id: character_id, name: name, map: map, node: node}

  @doc """
  The reservation of a map change: the target map and point, the Zone node that runs it and the parked player
  struct.
  """
  @spec map_change(pos_integer(), binary(), String.t(), {non_neg_integer(), non_neg_integer()}, node(), struct()) ::
          t()
  def map_change(character_id, name, map, {x, y}, node, player),
    do: %__MODULE__{
      kind: :map_change,
      character_id: character_id,
      name: name,
      map: map,
      node: node,
      x: x,
      y: y,
      player: player
    }

  @doc "The map-login entry of the reservation for the session's world and account."
  @spec entry(t(), Cluster.Registry.world_id(), pos_integer()) :: Entry.t()
  def entry(%__MODULE__{kind: :first_entry} = r, world_no, user_no),
    do: %Entry{
      kind: :first_entry,
      world_no: world_no,
      user_no: user_no,
      character_id: r.character_id,
      name: r.name,
      map: r.map
    }

  def entry(%__MODULE__{kind: :map_change} = r, world_no, user_no),
    do: %Entry{
      kind: :map_change,
      world_no: world_no,
      user_no: user_no,
      character_id: r.character_id,
      name: r.name,
      map: r.map,
      x: r.x,
      y: r.y,
      player: r.player
    }
end
