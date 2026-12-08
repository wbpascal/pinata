defmodule WorldManager.StartingItems do
  @moduledoc """
  The placement rule of starting items, shared by character creation (D02 §3.3) and the tutorial skip (D02 §8): rows
  in file order; the first weapon (ItemInfo class `:weapon`) goes to box 8 at the slot of its `Equip` (a hand), every
  other item to box 9 with slots counting up from 0. An item without `ItemInfo` row and a first weapon for no hand
  are unusable.
  """

  @type row :: %{:item_id => integer(), :lot => integer(), optional(atom()) => term()}
  @type placed :: %{box: 8 | 9, slot: non_neg_integer(), item_id: non_neg_integer(), lot: pos_integer()}

  @doc """
  Places the rows of a default item table; `{:error, :unusable_item}` when a row cannot be placed.
  """
  @spec place([row()]) :: {:ok, [placed()]} | {:error, :unusable_item}
  def place(rows) do
    rows
    |> Enum.reduce_while({:ok, [], 0, false}, fn row, {:ok, acc, next, equipped?} ->
      case GameData.item(row.item_id) do
        {:ok, {%{class: :weapon, equip: equip}, _server}} when not equipped? and equip in [:lefthand, :righthand] ->
          slot = GameData.ItemInfo.equip_slot(equip)
          {:cont, {:ok, [%{box: 8, slot: slot, item_id: row.item_id, lot: row.lot} | acc], next, true}}

        {:ok, {%{class: :weapon}, _server}} when not equipped? ->
          {:halt, {:error, :unusable_item}}

        {:ok, _item} ->
          {:cont, {:ok, [%{box: 9, slot: next, item_id: row.item_id, lot: row.lot} | acc], next + 1, equipped?}}

        :error ->
          {:halt, {:error, :unusable_item}}
      end
    end)
    |> case do
      {:ok, acc, _next, _equipped?} -> {:ok, Enum.reverse(acc)}
      {:error, _} = error -> error
    end
  end
end
