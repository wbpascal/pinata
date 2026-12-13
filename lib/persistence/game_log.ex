defmodule Persistence.GameLog do
  @moduledoc """
  Private to `Persistence`: the `game_log` table and its one writer (ADR 0014). An operation that changes stored
  state calls `write/4` inside its own `repo.transact`, as its last statement, and returns its error: a failed insert
  rolls the action back. The event types are a closed set of our own, stored as text; an issue that logs a new action
  adds its type here. The setting `game_log.enabled` switches the writing off (`configure/1`).
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @types [
    :character_created,
    :character_deleted,
    :world_entered,
    :world_left,
    :item_created,
    :world_lost,
    :item_bought,
    :item_sold,
    :item_bought_back,
    :item_used,
    :item_merged,
    :item_lot_moved,
    :item_split,
    :item_moved,
    :gm_item_created,
    :gm_cen_added,
    :gm_item_destroyed,
    :rename_right_granted,
    :character_renamed,
    :soul_stones_bought,
    :soul_stone_used,
    :item_dropped,
    :item_drop_returned,
    :item_picked_up,
    :item_destroyed,
    :storage_cen_deposited,
    :storage_cen_withdrawn,
    :item_expired,
    :kq_item_removed
  ]

  @type type ::
          :character_created
          | :character_deleted
          | :world_entered
          | :world_left
          | :item_created
          | :item_dropped
          | :item_drop_returned
          | :item_picked_up
          | :item_destroyed
          | :item_bought
          | :item_sold
          | :item_bought_back
          | :world_lost
          | :item_used
          | :item_merged
          | :item_lot_moved
          | :item_split
          | :item_moved
          | :gm_item_created
          | :gm_cen_added
          | :gm_item_destroyed
          | :rename_right_granted
          | :character_renamed
          | :soul_stones_bought
          | :soul_stone_used
          | :storage_cen_deposited
          | :storage_cen_withdrawn
          | :item_expired
          | :kq_item_removed

  @type fields :: %{
          optional(:account_id) => pos_integer(),
          optional(:character_id) => pos_integer(),
          optional(:actor_account_id) => pos_integer(),
          optional(:map) => String.t(),
          optional(:item_key) => pos_integer(),
          optional(:item_id) => non_neg_integer(),
          optional(:count) => integer(),
          optional(:cen_delta) => integer(),
          optional(:cen_after) => integer(),
          optional(:other_character_id) => pos_integer(),
          optional(:details) => %{optional(String.t()) => term()}
        }

  schema "game_log" do
    field :logged_at, :utc_datetime
    field :type, :string
    field :account_id, :integer
    field :character_id, :integer
    field :actor_account_id, :integer
    field :map, :string
    field :item_key, :integer
    field :item_id, :integer
    field :count, :integer
    field :cen_delta, :integer
    field :cen_after, :integer
    field :other_character_id, :integer
    field :details, :map
  end

  @doc "Switches the writing on or off; `Persistence.Supervisor` calls it with `game_log.enabled` at every start."
  @spec configure(boolean()) :: :ok
  def configure(enabled?) when is_boolean(enabled?), do: Application.put_env(:pinata, :game_log_enabled, enabled?)

  @doc "Whether `write/4` writes a row. Without `configure/1` (release commands) the log is on."
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:pinata, :game_log_enabled, true)

  @doc """
  Inserts one row of the type at `logged_at` (from `Clock`, set by the operation). Call it inside the operation's
  `repo.transact`; on `{:error, :database}` the operation leaves the transaction with that result. A database error
  raises and is caught by the operation's transaction, which rolls back.
  """
  @spec write(Persistence.Repo.t(), type(), DateTime.t(), fields()) :: :ok | {:error, :database}
  def write(repo, type, %DateTime{} = logged_at, fields) when type in @types do
    if enabled?() do
      row = Map.merge(fields, %{type: Atom.to_string(type), logged_at: logged_at})

      case repo.insert_all(__MODULE__, [row]) do
        {1, _} -> :ok
        _other -> {:error, :database}
      end
    else
      :ok
    end
  end
end
