defmodule Zone.Shop do
  @moduledoc """
  The goods of a merchant and its shop window (pure; no process). A `ShineNPC` row with `Role` `Merchant` and
  `RoleArg0` `Item`, `WeaponTitle`, `Weapon` or `Skill` is a merchant of that kind (`kind/1`); its shop list is the
  file or folder of `tables/NPCItemList` named after its `MobName` (`GameData.NpcItemList`), found byte for byte.

  `goods/1` turns the shop list into `{slot, item id}` pairs, as `NPCItemList::ItemListOption::ilo_PacketMake`
  @ FUN_004c4de0 does: the tabs are the tables named `Tab` plus two digits in ascending name order, or the one table
  of a single file (any other table name is not part of the shop list); per tab the rows in ascending `Rec` order, row
  number `p` (from 0) and column `c` (0 to 5) give the slot `(p * 6 + c) band 0xFF`. An empty cell (`-`) or a name
  with no item gets no good but still counts its slot; the item of a name is the `id` of the last `ItemInfo` row with
  that `InxName`. Which of two tables of equal name the original reads was not verified.

  `window/3` is the shop window of `NPCRole_Merchant::nrm_ShopMenuOpen` @ FUN_004c26b0 (Z02 §6.5,
  capture-validation §8.1): `Item` and `WeaponTitle` `0x3C0B`, `Weapon` `0x3C09`, `Skill` `0x3C0A`, with every good
  of the list, also those a purchase will refuse.

  `problems/0` names, for the `warning` lines of `Zone.Maps` at start-up, every merchant (also on maps that do not
  run, once per `MobName`) without a shop list and every name of a shop list with no item. `ItemMerchantInfo`,
  `MarketIndex` and `City` are not loaded (issue 165, point 4).

  `price/1` is what a merchant asks for one of a good (`Zone.ShopTrade`). Cen is the only currency: a good is sold
  for its `BuyPrice` in cen, and refused, first match wins (the order of the original, Z04 §2.1), when it has a row in
  `ItemMoney.shn` (paid with items), a `BuyGToken`, a `BuyFame` or a `BuyGBCoin` other than 0, or no `BuyPrice`. Of
  the goods of the 2016 shop lists 513 are paid with items, 4 with guild tokens, 143 with fame, 4 with gamble coins
  and 69 have no price. `sells?/2` tells whether an item is on the shop list of a merchant.
  """

  alias GameData.NpcItemList
  alias Proto.Packets.MenuShopopentableItemCmd
  alias Proto.Packets.MenuShopopentableSkillCmd
  alias Proto.Packets.MenuShopopentableWeaponCmd

  @type kind :: :item | :weapon | :skill | :weapon_title
  @type good :: {slot :: 0..255, item_id :: non_neg_integer()}
  @type refusal :: :item_money | :guild_token | :fame | :coin | :none
  @type price :: {:cen, pos_integer()} | {:refused, refusal()}

  @columns [:column00, :column01, :column02, :column03, :column04, :column05]

  @doc "The kind of shop of an NPC row: a `Merchant` of `Item`, `WeaponTitle`, `Weapon` or `Skill`."
  @spec kind(GameData.ShineNpc.t()) :: {:ok, kind()} | :error
  def kind(%GameData.ShineNpc{role: "Merchant", role_arg: "Item"}), do: {:ok, :item}
  def kind(%GameData.ShineNpc{role: "Merchant", role_arg: "WeaponTitle"}), do: {:ok, :weapon_title}
  def kind(%GameData.ShineNpc{role: "Merchant", role_arg: "Weapon"}), do: {:ok, :weapon}
  def kind(%GameData.ShineNpc{role: "Merchant", role_arg: "Skill"}), do: {:ok, :skill}
  # role and argument are text of a data table, not a closed set
  def kind(%GameData.ShineNpc{}), do: :error

  @doc "The goods of the merchant of a mob name, in window order; `:error` when it has no shop list."
  @spec goods(binary()) :: {:ok, [good()]} | :error
  def goods(mob_name) do
    case cells(mob_name) do
      :error -> :error
      {:ok, cells} -> {:ok, for({slot, _name, {:ok, id}} <- cells, do: {slot, id})}
    end
  end

  @doc "Whether the item is on the shop list of the merchant of a mob name."
  @spec sells?(binary(), non_neg_integer()) :: boolean()
  def sells?(mob_name, item_id) do
    case goods(mob_name) do
      {:ok, goods} -> Enum.any?(goods, fn {_slot, id} -> id == item_id end)
      :error -> false
    end
  end

  @doc """
  The price of one of a good: `{:cen, BuyPrice}`, or `{:refused, why}` for a good paid with items, guild tokens, fame
  or gamble coins or without a price, checked in this order.
  """
  @spec price(GameData.ItemInfo.t()) :: price()
  def price(%GameData.ItemInfo{} = info) do
    cond do
      match?({:ok, _row}, GameData.fetch(GameData.ItemMoney, info.inx_name)) -> {:refused, :item_money}
      info.buy_g_token != 0 -> {:refused, :guild_token}
      info.buy_fame != 0 -> {:refused, :fame}
      info.buy_gb_coin != 0 -> {:refused, :coin}
      info.buy_price <= 0 -> {:refused, :none}
      true -> {:cen, info.buy_price}
    end
  end

  @doc "The shop window of a merchant kind for the NPC handle with the goods."
  @spec window(kind(), 0..0xFFFF, [good()]) ::
          MenuShopopentableItemCmd.t() | MenuShopopentableWeaponCmd.t() | MenuShopopentableSkillCmd.t()
  def window(:item, handle, goods), do: table(MenuShopopentableItemCmd, handle, goods)
  def window(:weapon_title, handle, goods), do: table(MenuShopopentableItemCmd, handle, goods)
  def window(:weapon, handle, goods), do: table(MenuShopopentableWeaponCmd, handle, goods)
  def window(:skill, handle, goods), do: table(MenuShopopentableSkillCmd, handle, goods)

  @doc """
  The problems of the shop lists, in `ShineNPC` row order, one merchant name once: a merchant without a shop list,
  and each name of a shop list that is no item.
  """
  @spec problems() :: [String.t()]
  def problems do
    GameData.all(GameData.ShineNpc)
    |> Enum.filter(&match?({:ok, _kind}, kind(&1)))
    |> Enum.map(& &1.mob_name)
    |> Enum.uniq()
    |> Enum.flat_map(&problems/1)
  end

  defp problems(mob_name) do
    case cells(mob_name) do
      :error ->
        ["merchant #{mob_name} sells nothing: no shop list in tables/NPCItemList"]

      {:ok, cells} ->
        for {_slot, name, :error} <- cells, do: "shop list of #{mob_name}: no item named #{name}, left out"
    end
  end

  defp table(mod, handle, goods),
    do:
      struct!(mod,
        item_num: length(goods),
        npc_handle: handle,
        items: for({slot, id} <- goods, into: <<>>, do: <<slot, id::little-16>>)
      )

  # -> {:ok, [{slot, name, {:ok, item id} | :error}]} for the named cells, in window order; :error without a list
  defp cells(mob_name) do
    case GameData.lookup(NpcItemList, :file, mob_name) do
      [] ->
        :error

      rows ->
        tabs =
          rows
          |> Enum.filter(&tab?(&1.table))
          |> Enum.group_by(& &1.table)
          |> Enum.sort_by(fn {table, _rows} -> table end)

        {:ok, Enum.flat_map(tabs, fn {_table, tab_rows} -> tab_cells(tab_rows) end)}
    end
  end

  defp tab?(""), do: true
  defp tab?(<<"Tab", a, b>>) when a in ?0..?9 and b in ?0..?9, do: true
  defp tab?(_table), do: false

  defp tab_cells(rows) do
    rows
    |> Enum.sort_by(& &1.rec)
    |> Enum.with_index()
    |> Enum.flat_map(fn {row, p} ->
      for {field, c} <- Enum.with_index(@columns), name = Map.fetch!(row, field), name != nil do
        {Bitwise.band(p * 6 + c, 0xFF), name, item(name)}
      end
    end)
  end

  defp item(name) do
    case GameData.lookup(GameData.ItemInfo, :inx_name, name) do
      [] -> :error
      rows -> {:ok, List.last(rows).id}
    end
  end
end
