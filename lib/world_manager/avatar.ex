defmodule WorldManager.Avatar do
  @moduledoc false

  import Bitwise

  alias Persistence.Equipment
  alias Proto.Packets.Avatar
  alias Proto.Packets.AvatarDeleteInfo

  @spec from_character(Persistence.character()) :: Avatar.t()
  def from_character(c) do
    {{y, mo, d}, {h, mi, s}} = Clock.local_time(DateTime.to_unix(c.kq_date))
    date = (y &&& 0xF) ||| mo <<< 4 ||| d <<< 8 ||| h <<< 13 ||| mi <<< 18

    %Avatar{
      chrregnum: c.id,
      name: c.name,
      level: c.level,
      slot: c.slot,
      # The list still says "RouT" for tutorial state 0; a skip enters on the stored map (P02-B33 fixed narrowly).
      loginmap: if(c.tutorial_state == 0, do: "RouT", else: c.login_map),
      delinfo: %AvatarDeleteInfo{year: 0, month: 0, day: 0, hour: 0, min: 0},
      gender: c.gender,
      chrclass: c.class,
      race: c.race,
      hairtype: c.hair,
      haircolor: c.hair_color,
      faceshape: c.face,
      equip: for(slot <- Equipment.look_slots(), do: Equipment.item_id(c.equipment, slot)),
      upgrade_lefthand: Equipment.upgrade(c.equipment, 10),
      upgrade_righthand: Equipment.upgrade(c.equipment, 12),
      upgrade_body: Equipment.upgrade(c.equipment, 7),
      upgrade_leg: Equipment.upgrade(c.equipment, 19),
      upgrade_shoes: Equipment.upgrade(c.equipment, 21),
      upgrade_unused: 0xF,
      kq_handle: 0xFFFFFFFF,
      kq_map_name: c.kq_map,
      kq_x: c.kq_x,
      kq_y: c.kq_y,
      kq_date: <<date::little-24>>,
      kq_date_unused: 0,
      kq_date_sec: s,
      need_change_id: 0,
      change_id_init: 0x64,
      change_id_row_no: 0,
      tutorial_state: c.tutorial_state,
      tutorial_step: c.tutorial_step
    }
  end

  @doc "The AVATAR of 0x1406: as stored, without the two changes the character list makes (capture-validation §16.3)."
  @spec created(Persistence.character()) :: Avatar.t()
  def created(c), do: %{from_character(c) | loginmap: c.login_map, change_id_init: 0}
end
