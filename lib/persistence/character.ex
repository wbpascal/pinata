defmodule Persistence.Character do
  @moduledoc """
  Private to `Persistence`: the `characters` table. `name` and `name_key` are bytes; the key has ASCII letters
  lower-cased. `deleted_at` is set by the delete: a deleted character keeps its row and everything it owns.
  `rename_right` is the rename right that a rename item sets and the rename on the character list spends;
  `rename_resets_relations` is set with it by the premium item.
  """

  use Ecto.Schema

  import Ecto.Query, only: [from: 2]

  @type t :: %__MODULE__{}

  schema "characters" do
    field :world_id, :integer
    field :account_id, :integer
    field :slot, :integer
    field :name, :binary
    field :name_key, :binary
    field :level, :integer
    field :login_map, :string
    field :race, :integer
    field :class, :integer
    field :gender, :integer
    field :hair, :integer
    field :hair_color, :integer
    field :face, :integer
    field :kq_map, :string
    field :kq_x, :integer
    field :kq_y, :integer
    field :kq_date, :utc_datetime
    field :tutorial_state, :integer
    field :tutorial_step, :integer
    field :exp, :integer, default: 0
    field :login_x, :integer, default: 0
    field :login_y, :integer, default: 0
    field :hp, :integer, default: 0
    field :sp, :integer, default: 0
    field :money, :integer, default: 0
    field :hp_stones, :integer, default: 0
    field :sp_stones, :integer, default: 0
    field :play_minutes, :integer, default: 0
    field :logout_at, :utc_datetime
    field :admin_level, :integer, default: 0
    field :deleted_at, :utc_datetime
    field :rename_right, :boolean, default: false
    field :rename_resets_relations, :boolean, default: false
  end

  @doc "The characters that are not deleted. Every query of `Persistence` on characters starts here, except the restore."
  @spec live() :: Ecto.Query.t()
  def live, do: from(c in __MODULE__, where: is_nil(c.deleted_at))

  @doc "The unique key of a name: ASCII letters lower-cased, byte-wise (the name is not UTF-8 in general)."
  @spec name_key(binary()) :: binary()
  def name_key(name), do: for(<<b <- name>>, into: <<>>, do: <<if(b in ?A..?Z, do: b + 32, else: b)>>)
end
