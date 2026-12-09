defmodule Zone.GroundItemTest do
  use ExUnit.Case, async: true

  alias Zone.GroundItem

  # 0x1C0A of 26_12_04_53_items-bound-storage-arrange-equip-briefs: LeatherBoots at (7238, 8952), dropped by 8007
  @captured Base.decode16!("05290000461c0000f8220000471f08", case: :lower)

  defp player(handle, id) do
    character = %{
      id: id,
      slot: 0,
      name: "P#{handle}",
      level: 1,
      exp: 0,
      login_map: "RouN",
      login_x: 7238,
      login_y: 8952,
      hp: 1,
      sp: 1,
      hp_stones: 0,
      sp_stones: 0,
      race: 0,
      class: 1,
      gender: 0,
      hair: 0,
      hair_color: 0,
      face: 0,
      admin_level: 0
    }

    %Zone.Player{
      character: character,
      max_hp: character.hp,
      max_sp: character.sp,
      world_no: 0,
      map: "RouN",
      x: 7238,
      y: 8952,
      walk_speed: 33,
      run_speed: 127,
      map_type: 0,
      equipment: Persistence.Equipment.new([]),
      address: "127.0.0.1",
      last_good: {7238, 8952},
      handle: handle,
      mode: 1,
      dimension: 2
    }
  end

  defp instance do
    items =
      Zone.Items.new(%{world_id: 0, account_id: 1, character_id: 1}, %{
        cen: 0,
        hp_stones: 0,
        sp_stones: 0,
        instances: [
          %{key: 7, box: 9, slot: 4, item_id: 0, lot: 1, upgrade: 0, expires_at: nil, attributes: %{}}
        ]
      })

    {:ok, instance} = Zone.Items.fetch(items, 9, 4)
    instance
  end

  setup do
    dropper = player(8007, 1)
    item = GroundItem.new(10_501, {7238, 8952}, dropper, instance(), %{looting: 20_000, vanish: 60_000}, 1000)
    %{dropper: dropper, other: player(8008, 2), item: item}
  end

  test "new/6: the dropper's dimension and right, both times from now", %{item: item} do
    assert %GroundItem{dimension: 2, sub_layer: 0, dropper: 8007, right: {:character, 1}} = item
    assert {item.right_until, item.vanish_at} == {21_000, 61_000}
  end

  test "brief/2 equals the captured 0x1C0A for the dropper, with byte 0 for another player", ctx do
    assert Proto.encode(GroundItem.brief(ctx.item, ctx.dropper)) == <<0x0A, 0x1C>> <> @captured
    other = Proto.encode(GroundItem.brief(ctx.item, ctx.other))
    assert other == <<0x0A, 0x1C>> <> binary_part(@captured, 0, 14) <> <<0>>
    refute GroundItem.may_pick_up?(ctx.item, ctx.other)
  end

  test "once the right is :all, 8 for everyone", ctx do
    item = %{ctx.item | right: :all}
    assert GroundItem.brief(item, ctx.other).attr == 8
    assert GroundItem.brief(item, ctx.dropper).attr == 8
  end
end
