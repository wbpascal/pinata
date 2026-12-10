defmodule Persistence.AccountStorage do
  @moduledoc """
  Private to `Persistence`: the `account_storages` table, the cen of the account storage. One row per world and
  account, created by the first deposit; no row means 0. The items of the storage are `item_instances` of box 6.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key false
  schema "account_storages" do
    field :world_id, :integer
    field :account_id, :integer
    field :cen, :integer, default: 0
  end
end
