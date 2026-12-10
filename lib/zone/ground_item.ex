defmodule Zone.GroundItem do
  @moduledoc """
  A ground item (`GLOSSARY.md`): an item instance that lies on a map instance after a drop, an object of the map
  instance's state (`Zone.MapInstance`, "Ground items") with an object handle from 10500 to 13499, shown with
  `0x1C0A` and removed with `0x1805` (`docs/technical/sight.md`, "Ground items").

  `dropper` is the object handle of the player that dropped it (`drop_mob_handle` of `0x1C0A`). `instance` keeps the
  item key and the attribute; its box and slot are the cell it left. `right` is the pick-up right: the dropper's
  character alone until `right_until`, then everyone (`:all`). At `vanish_at` the ground item vanishes. Both times
  are `Clock.monotonic_time(:millisecond)` values, compared on the map instance's tick.

  A ground item is picked up through `Zone.MapInstance.pick_up/4` (`Zone.PickUp`).

  `attr` bit 3 (value 8) of `0x1C0A` tells the receiver that it may pick the item up. Z18-B16 fixed: the original
  sends the bit it computed for one receiver to all, in `0x1C0B` the stale bit of the last one; here it is computed
  for each receiver (`brief/2`). The party, raid, dice and quest-only rules of the right come with their milestones.
  """

  alias Proto.Packets.BriefinfoDropeditemCmd

  @enforce_keys [:handle, :x, :y, :dimension, :dropper, :instance, :right, :right_until, :vanish_at]
  defstruct @enforce_keys ++ [sub_layer: 0]

  @type t :: %__MODULE__{
          handle: 10_500..13_499,
          x: non_neg_integer(),
          y: non_neg_integer(),
          dimension: integer(),
          sub_layer: 0,
          dropper: 0..0xFFFF,
          instance: Zone.Items.Instance.t(),
          right: {:character, pos_integer()} | :all,
          right_until: integer(),
          vanish_at: integer()
        }

  @type times :: %{looting: non_neg_integer(), vanish: non_neg_integer()}

  @doc """
  The ground item of an instance the player dropped, at `point`, in the player's dimension: the dropper alone has the
  pick-up right for `looting` ms after `now`, the item vanishes `vanish` ms after `now`.
  """
  @spec new(10_500..13_499, Zone.Grid.point(), Zone.Player.t(), Zone.Items.Instance.t(), times(), integer()) :: t()
  def new(handle, {x, y}, %Zone.Player{handle: dropper} = player, %Zone.Items.Instance{} = instance, times, now)
      when is_integer(dropper) do
    %__MODULE__{
      handle: handle,
      x: x,
      y: y,
      dimension: player.dimension,
      dropper: dropper,
      instance: instance,
      right: {:character, player.character.id},
      right_until: now + times.looting,
      vanish_at: now + times.vanish
    }
  end

  @doc "Whether the player may pick the item up: everyone once the right is `:all`, before that the dropper's character."
  @spec may_pick_up?(t(), Zone.Player.t()) :: boolean()
  def may_pick_up?(%__MODULE__{right: :all}, %Zone.Player{}), do: true
  def may_pick_up?(%__MODULE__{right: {:character, id}}, %Zone.Player{character: %{id: id}}), do: true
  def may_pick_up?(%__MODULE__{right: {:character, _id}}, %Zone.Player{}), do: false

  @doc "The appear packet `0x1C0A` of the item for one viewer: `attr` 8 when the viewer may pick it up, else 0."
  @spec brief(t(), Zone.Player.t()) :: BriefinfoDropeditemCmd.t()
  def brief(%__MODULE__{} = item, %Zone.Player{} = viewer) do
    %BriefinfoDropeditemCmd{
      handle: item.handle,
      item_id: item.instance.item_id,
      x: item.x,
      y: item.y,
      drop_mob_handle: item.dropper,
      attr: if(may_pick_up?(item, viewer), do: 8, else: 0)
    }
  end
end
