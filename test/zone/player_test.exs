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
      world_no: 200,
      map: "Rou",
      x: 500,
      y: 600,
      walk_speed: 33,
      run_speed: 127,
      map_type: 0,
      equipment: Persistence.Equipment.new([]),
      max_hp: character.hp,
      max_sp: character.sp,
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

  test "new/5: the maxima are the HP and SP of the loaded character, hp_order 1" do
    character = %{player().character | hp: 633, sp: 738, login_x: 10, login_y: 20}

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: 1,
      character_id: 1,
      name: "P",
      map: "Rou"
    }

    assert {:ok, %Zone.Player{max_hp: 633, max_sp: 738, hp_order: 1}} =
             Zone.Player.new(character, Persistence.Equipment.new([]), entry, "10.0.0.1", self())
  end

  test "reset/2: the maxima become the current HP and SP, hp_order 1" do
    before = %{player() | character: %{player().character | hp: 444, sp: 591}, max_hp: 633, max_sp: 738, hp_order: 9}
    p = Zone.Player.reset(before, {1100, 1200})
    assert {p.max_hp, p.max_sp, p.hp_order} == {444, 591, 1}
  end

  test "reset/2: the point and a fresh arrival; handle, direction, stance and emote state kept" do
    before = player()
    p = Zone.Player.reset(before, {1100, 1200})

    assert {p.x, p.y, p.last_good} == {1100, 1200, {1100, 1200}}
    assert {p.mode, p.dimension, p.sub_layer, p.mover, p.move, p.chat} == {0, 0, 0, :none, :none, @fresh_chat}

    assert {p.handle, p.dir, p.stance, p.emoticon, p.map, p.conn, p.address} ==
             {8001, 17, 2, {7, 0}, "Rou", before.conn, "10.0.0.1"}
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
end
