defmodule Zone.PlayerTest do
  use ExUnit.Case, async: true

  defp player do
    character = %{
      id: 1,
      slot: 0,
      name: "P",
      level: 1,
      exp: 0,
      login_map: "Rou",
      login_x: 0,
      login_y: 0,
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
      world_no: 200,
      map: "Rou",
      x: 500,
      y: 600,
      walk_speed: 33,
      run_speed: 127,
      map_type: 0,
      equipment: Persistence.Equipment.new([]),
      address: "10.0.0.1",
      conn: self(),
      last_good: {500, 600},
      handle: 8001,
      mode: 1,
      dir: 17,
      dimension: 3,
      sub_layer: 3,
      stance: 2,
      emoticon: {7, 0},
      move: struct(Proto.Packets.ActSomeonemovewalkCmd),
      chat: %{ring: [1], block_until: 5, probation_until: 6, next_shout: 7}
    }
  end

  @fresh_chat Zone.Player.__struct__().chat

  # A player after `&sethp 1` / `&setsp 1`: lowered HP and SP, the maxima of the arrival and a used `hp_order`.
  defp lowered do
    p = player()
    %{p | character: %{p.character | hp: 1, sp: 1}, max_hp: 300, max_sp: 120, hp_order: 7}
  end

  defp assert_hp_kept(p) do
    assert {p.hp_order, p.max_hp, p.max_sp, p.character.hp, p.character.sp} == {1, 300, 120, 1, 1}
    assert %{max_hp: 300, max_sp: 120} = Zone.MapEntry.Placeholders.parameters(p)

    [%Proto.Packets.CharChangeparamchangeCmd{params: params}, hp, sp, _lp] =
      Zone.MapEntry.Placeholders.parameter_refresh(p)

    values = Map.new(params, &{&1.flag, &1.value})
    assert {values[0x10], values[0x11]} == {300, 120}
    assert hp == %Proto.Packets.BatHpchangeCmd{hp: 1, order: 1}
    assert sp == %Proto.Packets.BatSpchangeCmd{sp: 1}
  end

  test "reset/2: the point and a fresh arrival; handle, direction, stance and emote state kept" do
    before = player()
    p = Zone.Player.reset(before, {1100, 1200})

    assert {p.x, p.y, p.last_good} == {1100, 1200, {1100, 1200}}
    assert {p.mode, p.dimension, p.sub_layer, p.mover, p.move, p.chat} == {0, 0, 0, :none, :none, @fresh_chat}

    assert {p.handle, p.dir, p.stance, p.emoticon, p.map, p.conn, p.address} ==
             {8001, 17, 2, {7, 0}, "Rou", before.conn, "10.0.0.1"}
  end

  test "reset/2: hp_order back to 1; the maxima and the lowered HP and SP kept" do
    assert_hp_kept(Zone.Player.reset(lowered(), {1100, 1200}))
  end

  test "arrive/4: after a map change hp_order is 1 and the 0x1802 / refresh carry the old maxima" do
    entry = %{kind: :map_change, map: "RouVal01", x: 1100, y: 1200}
    assert {:ok, p} = Zone.Player.arrive(lowered(), entry, "10.0.0.2", self())
    assert_hp_kept(p)
  end

  test "arrive/4: as reset/2, plus the new map, address and connection; handle and direction reset too" do
    conn = spawn(fn -> :ok end)
    entry = %{kind: :map_change, map: "RouVal01", x: 1100, y: 1200}
    assert {:ok, p} = Zone.Player.arrive(player(), entry, "10.0.0.2", conn)
    [field | _] = GameData.lookup(GameData.FieldList, :map_id_client, "RouVal01")

    assert {p.x, p.y, p.last_good} == {1100, 1200, {1100, 1200}}
    assert {p.mode, p.dimension, p.sub_layer, p.mover, p.move, p.chat} == {0, 0, 0, :none, :none, @fresh_chat}
    assert {p.handle, p.dir} == {:none, 90}
    assert {p.map, p.map_type, p.address, p.conn} == {"RouVal01", field.kq, "10.0.0.2", conn}
    assert {p.stance, p.emoticon} == {2, {7, 0}}
  end

  test "new/5: max_hp and max_sp are the stored HP and SP, hp_order 1" do
    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: 1,
      character_id: 1,
      name: "P",
      map: "RouN"
    }

    character = %{player().character | hp: 633, sp: 738}

    assert {:ok, p} = Zone.Player.new(character, Persistence.Equipment.new([]), entry, "10.0.0.1", self())
    assert {p.max_hp, p.max_sp, p.hp_order} == {633, 738, 1}
  end

  test "arrive/4 keeps max_hp and max_sp and resets hp_order" do
    before = %{player() | max_hp: 900, max_sp: 800, hp_order: 7}
    entry = %{kind: :map_change, map: "RouVal01", x: 1100, y: 1200}
    assert {:ok, p} = Zone.Player.arrive(before, entry, "10.0.0.2", self())
    assert {p.max_hp, p.max_sp, p.hp_order} == {900, 800, 1}
  end
end
