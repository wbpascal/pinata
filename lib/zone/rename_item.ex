defmodule Zone.RenameItem do
  @moduledoc """
  The rename item flow of the Zone connection (`Zone.Flow`, rule: `docs/technical/flow-modules.md`; flow:
  `docs/technical/flows/character-rename.md`), the first item flow. `0xB410 {slot}` uses the rename item of an
  inventory slot: an item with `ItemInfo.ItemFunc` 4 (`F_ChangeName`, "Name Change (Basic)", item 30175) or 5
  (`F_ChangeRelation`, "Name Change (Premium)", item 30176). `Persistence.grant_rename_right/3` gives the character
  the rename right, takes one from the lot and writes the game log row `rename_right_granted` in one transaction;
  the client then gets `0x3001` for the cell and `0xB413 {0x20B0, item id}`. The character list
  (`WorldManager.Avatar`) offers the rename at the next visit; `0xB409` spends the right. The flow owns the state
  field `items` and replaces it only on success (`Zone.Items.take_one/2`).

  The codes of `0xB413` (check order of `sp_NC_USER_CONNECTION_CHANGE_CHAR_ID_ITEM_USE_REQ` @ FUN_0051b090):

  | Code | Cause in the original | Here |
  |---|---|---|
  | `0x20B0` | the right was granted | the same |
  | `0x20B1` | player mode not 1, 2 or 6 | the connection is in the loading step (before `0x1803`) |
  | `0x20B2` | no field | cannot occur: a player in the world always has a map |
  | `0x20B3` | slot outside the inventory, empty cell, no item data | empty cell, unknown item, unreadable instance |
  | `0x20B4` | inventory or cell locked | cannot occur: there are no item locks yet |
  | `0x1A78` | `ItemFunc` not 4 or 5 | the same |
  | `0x20B5` | lot below 1 | cannot occur: a stored lot is at least 1 |
  | `0x20B6` | empty item data | cannot occur: an instance always has item data |
  | `0x20B9` | the right is already there (database) | the same; the item stays |
  | `0x20BA` | guild master (database) | left out: there are no guilds yet (`docs/roadmap.md`) |
  | `0x20B8` | other database failure | not sent: the connection closes with one `error` line |

  The codes that cannot occur have no clause. On a refusal the original sets the packet length to 6 and leaves the
  item field unwritten (stale bytes of the send buffer); here it is 0 for `0x20B1`, `0x20B3` and `0x1A78`, the item
  ID for `0x20B9`. The client reads the field only on `0x20B0`. The client shows one text for every code other than
  `0x20B0` and `0x20B9` ("Cannot use the item due to an Abnormal State.", Z01-B7, kept: it is a client text). The
  premium item stores `rename_resets_relations` with the right and clears nothing yet; the `0xB40F` notice to the
  zones is left out (`docs/roadmap.md`).

  Sources: `docs/pseudocode/zone/Z01` §9, Z30 §1.1 (`so_ply_ChangeCharIDUseAck` @ FUN_0051b810), D02 §14
  (`usp_Character_setChangeIDItemUsed`).
  """

  @behaviour Zone.Flow

  alias Proto.Packets.UserConnectionChangeCharIdItemUseAck
  alias Proto.Packets.UserConnectionChangeCharIdItemUseReq
  alias Zone.Items.Instance

  @inventory 9

  @type request :: {:use, Zone.Items.owner(), Instance.t(), resets_relations :: boolean()}
  @type result ::
          {:granted, Instance.t()}
          | {:already_granted, Instance.t()}
          | {:failed, Instance.t(), :not_found | :mismatch | :database}

  @doc "The check of `0xB410` in the loading step or in the world."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{step: :loading} = state, %UserConnectionChangeCharIdItemUseReq{}),
    do: {state, refuse(0x20B1, "not in the world")}

  def packet(
        %Zone.Handler{step: :in_world, items: %Zone.Items{} = items} = state,
        %UserConnectionChangeCharIdItemUseReq{slot: slot}
      ) do
    case Zone.Items.fetch(items, @inventory, slot) do
      {:ok, %Instance{} = instance} -> {state, use(items, instance, GameData.item(instance.item_id))}
      {:error, reason} when reason in [:empty, :unknown, :invalid] -> {state, no_item(slot)}
    end
  end

  defp use(items, instance, {:ok, {%{item_func: :change_name}, _server}}),
    do: [{:perform, {:rename_item, {:use, items.owner, instance, false}}}]

  defp use(items, instance, {:ok, {%{item_func: :change_relation}, _server}}),
    do: [{:perform, {:rename_item, {:use, items.owner, instance, true}}}]

  defp use(_items, instance, {:ok, {%{item_func: _other}, _server}}),
    do: refuse(0x1A78, "item #{instance.item_id} in inventory slot #{instance.slot} is no rename item")

  defp use(_items, instance, :error), do: no_item(instance.slot)

  defp no_item(slot), do: refuse(0x20B3, "no usable item in inventory slot #{slot}")

  defp refuse(code, reason),
    do: [
      {:log, :debug, "rename item refused: " <> reason},
      {:send, %UserConnectionChangeCharIdItemUseAck{error: code, used_item_id: 0}}
    ]

  @doc "Gives the rename right in the database (`Persistence.grant_rename_right/3`)."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:use, owner, %Instance{} = i, resets?}) do
    item = %{key: i.key, slot: i.slot, item_id: i.item_id, lot: i.lot}

    case Persistence.grant_rename_right(owner, item, resets?) do
      :ok -> {:granted, i}
      {:error, :already_granted} -> {:already_granted, i}
      {:error, reason} -> {:failed, i, reason}
    end
  end

  @doc "The answer to the result of a rename item use."
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:granted, %Instance{} = i}) do
    {items, content} = Zone.Items.take_one(items, i)
    cell = {@inventory, i.slot}

    {%{state | items: items},
     [
       {:log, :info, "rename right granted: character #{items.owner.character_id}, item #{i.item_id}"},
       {:send, Zone.Items.cell_change(cell, cell, content)},
       {:send, %UserConnectionChangeCharIdItemUseAck{error: 0x20B0, used_item_id: i.item_id}}
     ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:already_granted, %Instance{} = i}) do
    {state,
     [
       {:log, :debug, "rename item refused: character #{items.owner.character_id} has the rename right"},
       {:send, %UserConnectionChangeCharIdItemUseAck{error: 0x20B9, used_item_id: i.item_id}}
     ]}
  end

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:failed, %Instance{}, reason}) do
    text = "rename item use failed: character #{items.owner.character_id}, " <> failure(reason)
    {state, [{:close, :error, text}]}
  end

  defp failure(:mismatch), do: "the stored item differs from the item state"
  defp failure(:not_found), do: "character not found"
  defp failure(:database), do: "database failure"
end
