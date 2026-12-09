defmodule GameData.ItemUseEffect do
  @moduledoc """
  Schema of `ItemUseEffect.shn` (server data table): what using a consumable does, one row per item `InxName`
  (Z24 §1.2). Each row has three effects A, B and C, each a kind of the original's `UseEffectType` with a value. The
  abstate columns (`UseAbstateName`, `UseAbstateIndex`) are not read.

  This version builds only the potions (`potion?/1`): rows whose three effects are HP up (0), SP up (1), both (7,
  99,999 each) or none (6). 51 of the 240 rows of the 2016 data are potions in this sense; every other kind (poison,
  disease and curse removal, abstate, debuff removal, action items) waits for its milestone (`Zone.ItemUse`).
  `item_index` names the `ItemInfo` row by `InxName`; the later row wins when the name repeats there.
  """

  @behaviour GameData.Schema

  @effects %{
    0 => :hp_up,
    1 => :sp_up,
    2 => :poison_remove,
    3 => :disease_remove,
    4 => :abstate,
    5 => :curse_remove,
    6 => :none,
    7 => :hp_sp_all_up,
    8 => :debuff_all_remove,
    9 => :action_item
  }

  @potion_effects [:hp_up, :sp_up, :hp_sp_all_up, :none]

  @enforce_keys [:item_index, :use_effect_a, :use_value_a, :use_effect_b, :use_value_b, :use_effect_c, :use_value_c]
  defstruct @enforce_keys

  @type effect :: unquote(@effects |> Map.values() |> Enum.sort() |> Enum.reduce(&{:|, [], [&2, &1]}))

  @type t :: %__MODULE__{
          item_index: binary(),
          use_effect_a: effect(),
          use_value_a: integer(),
          use_effect_b: effect(),
          use_value_b: integer(),
          use_effect_c: effect(),
          use_value_c: integer()
        }

  @impl GameData.Schema
  @spec __schema__() :: GameData.Schema.t()
  def __schema__ do
    %{
      source: {:shn, "shn/ItemUseEffect.shn"},
      key: :item_index,
      columns: [
        item_index: {"ItemIndex", :string},
        use_effect_a: {"UseEffectA", {:enum, @effects}},
        use_value_a: {"UseValueA", :integer},
        use_effect_b: {"UseEffectB", {:enum, @effects}},
        use_value_b: {"UseValueB", :integer},
        use_effect_c: {"UseEffectC", {:enum, @effects}},
        use_value_c: {"UseValueC", :integer}
      ],
      indexes: [],
      references: [item_index: {GameData.ItemInfo, :inx_name}]
    }
  end

  @doc "The three effects of the row with their values, A, B, C."
  @spec effects(t()) :: [{effect(), integer()}]
  def effects(%__MODULE__{} = row),
    do: [{row.use_effect_a, row.use_value_a}, {row.use_effect_b, row.use_value_b}, {row.use_effect_c, row.use_value_c}]

  @doc "Whether the row is a potion: each of its three effects is HP up, SP up, both or none."
  @spec potion?(t()) :: boolean()
  def potion?(%__MODULE__{} = row), do: Enum.all?(effects(row), fn {effect, _value} -> effect in @potion_effects end)
end
