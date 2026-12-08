defmodule Persistence.ItemInstance do
  @moduledoc """
  Private to `Persistence`: the `item_instances` table (ADR 0015). `id` is the item key, issued by the database and
  never reused. The owner is a world, an account and a character; `character_id` is nil exactly for the account
  storage (box 6). Box 9 is the inventory, box 8 the equipment (`slot` the `ItemEquipEnum` number). `attributes`
  holds the fields of the item's attribute that differ from its default (`Proto.Packets.ItemAttr.to_stored/1`);
  `expires_at` is UTC in whole seconds (`Persistence.ItemOperation` cuts the microseconds).
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "item_instances" do
    field :world_id, :integer
    field :account_id, :integer
    field :character_id, :integer
    field :box, :integer
    field :slot, :integer
    field :item_id, :integer
    field :lot, :integer, default: 1
    field :upgrade, :integer, default: 0
    field :expires_at, :utc_datetime
    field :attributes, :map, default: %{}
  end
end
