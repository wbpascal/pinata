defmodule Zone.Player do
  @moduledoc """
  A player on a map instance: the loaded character, where it stands and the values the map-entry burst sends
  (`Zone.MapEntry`). Built by the Zone connection from the stored character and the session entry; the map
  instance sets `handle` and `mode` (0 after the entry, 1 after `0x1803`).

  `equipment` is the equipment look (`Persistence.Equipment`), built by the Zone connection from its item state
  (`Zone.Items.equipment/1`) at every map login. The item instances and the cen are not here: the connection holds
  them (`Zone.Items`, ADR 0015).

  `admin_level` is the stored admin level of the character (0 for a player, above 0 for a GM), read at every map
  login; the GM commands check it (`Zone.GmCommand`).

  `dir` is the direction the player faces (90 after the entry, the original's `0x1803` handler sets it; no column
  holds one). `dimension` and `sub_layer` decide with the sight radius who sees whom (`Zone.Sight`): objects see each
  other only in the same dimension or when one of them is in dimension -1, and the sub-layer (0 Base, 1 RangerStealth,
  2 Observer, 3 AdminHide, 4 GMDoor, 5 GMPlayer) decides one way whether an object is shown to another. Both are 0
  after the entry and on every map change; the GM commands `&hide`, `&show` and `&dimension` set them
  (`Zone.MapInstance.action/3`), `Zone.MapInstance.set_layer/4` too.

  Movement (`docs/technical/movement.md`): `mover` is the running move (`Zone.Mover`, `:none` while standing), `move`
  the last relayed move packet (`0x2018` / `0x201A`, sent again after an appear; `:none` after a stop), `last_good`
  the last position the block check accepted (the entry position at first), where a pull-back puts the player.

  Every arrival on a point (a map entry of a map change, a `0x1809` inside the map instance) shares one reset
  (`reset/2`).

  HP and SP (placeholder until milestone 4, which brings the real maxima): `max_hp` and `max_sp` are the HP and SP
  stored when the character was loaded (`new/5`), kept across map changes; `0x1802` and the flags 0x10 / 0x11 of
  `0x1035` send them. `character.hp` / `character.sp` are the current values, which `&sethp` / `&setsp` change
  between 1 and the maximum (`Zone.MapInstance.action/3`) and the saves store. After a relog the stored, possibly
  lowered HP is the maximum again. `hp_order` is the `hpchangeorder` of the last `0x240E`: 1 after every arrival
  (the entry burst sends order 1), every later `0x240E` sends the next value (16 bits, wrapping) and stores it.

  `chat` is the state of the chat spam filter and the shout delay (`Zone.Chat`): empty at every entry into a map
  instance, never stored.

  Actions (`docs/technical/flows/actions.md`): `stance` is 1 (normal) or 2 (combat), set by `0x2008`, and is the
  `mode` byte other players see in `0x1C06` once the player is in the world. `emoticon` is the emote state
  `{emoticon_id, emoticon_frame}` of `0x1C06`: `{0xFF, 0}` for a new player (the original's constructor), cleared to
  `{0xFF, 0xFFFF}` after `0x1803`, an accepted move, a jump and a stance change; `{id, 0}` after an emote `0x2020`,
  `{id, frame}` after an emote stop `0x2022`.

  HP and SP (`docs/technical/flows/item-use.md`): `max_hp` and `max_sp` are the maxima the map entry sends
  (`0x1802`, the `0x1035` flags 0x10 and 0x11) and the ceiling of a heal (`Zone.MapInstance.heal/4`). Until milestone
  4 computes real maxima they are the stored HP and SP of the character at its first map entry of the connection
  chain (`new/5`); a map change carries them with the parked player, a new login takes the stored values again.
  `hp_order` is the `hpchangeorder` of the last `0x240E` (Z09 §2.4): 1 after every arrival (the `0x240E` of the
  map-entry burst sends order 1), one more for each `0x240E` of a heal, wrapping at 16 bits.
  """

  @enforce_keys [
    :character,
    :world_no,
    :map,
    :x,
    :y,
    :walk_speed,
    :run_speed,
    :map_type,
    :equipment,
    :address,
    :last_good,
    :max_hp,
    :max_sp
  ]
  defstruct @enforce_keys ++
              [
                handle: :none,
                conn: :none,
                mode: 0,
                stance: 1,
                emoticon: {0xFF, 0},
                admin_level: 0,
                dir: 90,
                hp_order: 1,
                dimension: 0,
                sub_layer: 0,
                mover: :none,
                move: :none,
                chat: %{ring: [], block_until: :none, probation_until: :none, next_shout: :none},
                hp_order: 1
              ]

  @type t :: %__MODULE__{
          character: Persistence.loaded_character(),
          world_no: Cluster.Registry.world_id(),
          map: String.t(),
          x: non_neg_integer(),
          y: non_neg_integer(),
          walk_speed: non_neg_integer(),
          run_speed: non_neg_integer(),
          map_type: integer(),
          equipment: Persistence.Equipment.t(),
          address: String.t(),
          handle: :none | 8000..9499,
          conn: :none | pid(),
          mode: 0 | 1,
          stance: 1 | 2,
          emoticon: {0..255, 0..0xFFFF},
          admin_level: non_neg_integer(),
          max_hp: non_neg_integer(),
          max_sp: non_neg_integer(),
          hp_order: 0..0xFFFF,
          dir: 0..255,
          dimension: integer(),
          sub_layer: 0..5,
          last_good: Zone.Grid.point(),
          mover: :none | Zone.Mover.t(),
          move: :none | Proto.Packets.ActSomeonemovewalkCmd.t() | Proto.Packets.ActSomeonemoverunCmd.t(),
          chat: Zone.Chat.state(),
          max_hp: non_neg_integer(),
          max_sp: non_neg_integer(),
          hp_order: 0..0xFFFF
        }

  @doc """
  The player of a loaded character entering the map of the session entry. Speeds come from `ChrCommon`
  (`WalkSpeed`, `RunSpeed`), the map type from the first `FieldList` row of the map, `equipment` is the look the
  connection built from its item state (`Zone.Items.equipment/1`; its briefs: `Zone.Equipment`). A missing
  `ChrCommon` or `FieldList` row is `{:error, :game_data}`.
  """
  @spec new(
          Persistence.loaded_character(),
          Persistence.Equipment.t(),
          Cluster.Reservation.Entry.t(),
          String.t(),
          pid()
        ) :: {:ok, t()} | {:error, :game_data}
  def new(character, %Persistence.Equipment{} = equipment, %Cluster.Reservation.Entry{} = entry, address, conn) do
    with {:ok, %{argument: walk}} <- GameData.fetch(GameData.ChrCommon, "WalkSpeed"),
         {:ok, %{argument: run}} <- GameData.fetch(GameData.ChrCommon, "RunSpeed"),
         [field | _] <- GameData.lookup(GameData.FieldList, :map_id_client, entry.map) do
      {:ok,
       %__MODULE__{
         character: character,
         world_no: entry.world_no,
         map: entry.map,
         x: character.login_x,
         y: character.login_y,
         last_good: {character.login_x, character.login_y},
         walk_speed: walk,
         run_speed: run,
         map_type: field.kq,
         equipment: equipment,
         address: address,
         conn: conn,
         admin_level: character.admin_level,
         max_hp: character.hp,
         max_sp: character.sp
       }}
    else
      _missing -> {:error, :game_data}
    end
  end

  @doc """
  The reset every arrival on a point shares (`arrive/4`, `Zone.MapInstance.relocate/3`): the point, mode 0, HP change
  order 1, dimension and sub-layer 0, no mover, no move, a fresh chat state. Handle, maxima, direction, stance and
  emote state are kept.
  """
  @spec reset(t(), Zone.Grid.point()) :: t()
  def reset(%__MODULE__{} = player, {x, y}) do
    fresh = __struct__()

    %{
      player
      | x: x,
        y: y,
        last_good: {x, y},
        mode: fresh.mode,
        hp_order: fresh.hp_order,
        dimension: fresh.dimension,
        sub_layer: fresh.sub_layer,
        mover: fresh.mover,
        move: fresh.move,
        chat: fresh.chat,
        hp_order: fresh.hp_order
    }
  end

  @doc "The parked player of a map change on its new map: the reserved map and position, everything of the old map instance reset."
  @spec arrive(
          t(),
          %{
            :kind => :map_change,
            :map => String.t(),
            :x => non_neg_integer(),
            :y => non_neg_integer(),
            optional(atom()) => term()
          },
          String.t(),
          pid()
        ) :: {:ok, t()} | {:error, :game_data}
  def arrive(%__MODULE__{} = player, %{kind: :map_change, map: map, x: x, y: y}, address, conn) do
    case GameData.lookup(GameData.FieldList, :map_id_client, map) do
      [field | _] ->
        fresh = __struct__()

        # a new connection: handle and direction are reset too; relocate/3 of the map instance keeps both
        {:ok,
         %{
           reset(player, {x, y})
           | map: map,
             map_type: field.kq,
             address: address,
             conn: conn,
             handle: fresh.handle,
             dir: fresh.dir
         }}

      [] ->
        {:error, :game_data}
    end
  end

  @doc "The values a save of the character stores (the saves of `Zone.Presence`)."
  @spec saved(t()) :: Persistence.saved_character()
  def saved(%__MODULE__{} = p), do: %{map: p.map, x: p.x, y: p.y, hp: p.character.hp, sp: p.character.sp}
end
