defmodule Replay.Masks do
  @moduledoc """
  Global mask and handle lists of the replay harness (ADR 0008) and the resolution of field paths to byte ranges.

  A mask `{module, path, reason}` excludes a field from the byte comparison. A handle `{module, path, namespace,
  reason}` is a field whose value the server picks anew in each run; the harness maps the captured value to the
  received one. A field path is a field name or a list of names through nested structs and arrays. Every entry needs
  a reason. Ranges are whole bytes, a `bits` field masks its whole byte.

  A mask path is a field path or one of four forms: `{:bits, field_path, mask}` excludes only the bits set in `mask`
  of a one-byte field, `{:last, n}` the last `n` bytes of the payload, `{:from, fun}` everything from the offset
  `fun.(payload)` to the end, `{:ranges, fun}` the `{offset, size}` byte ranges `fun.(payload)` returns. A handle
  path is always a field path.

  The handle namespace `:object` is bound per map (the map of a connection comes from `map_names/0`); `0xFFFF` in
  a 2-byte `:object` field means "no object" and passes unmapped. Every other namespace is global. Ground items and
  the player or mob that dropped one are object handles. Item keys have no entry: no client packet carries one, the
  item packets hold `{itemid, attr}` only. The buy-back handle of 0x305C has none either: it counts from 0 in sale
  order and is compared exactly.

  Masks and handles of packets that `lib/proto/` does not define yet sit on the stand-ins of `Replay.Unbuilt`.
  """

  import Bitwise

  @type field_path :: atom() | [atom()]
  @type path ::
          field_path()
          | {:bits, field_path(), 1..255}
          | {:last, pos_integer()}
          | {:from, (binary() -> non_neg_integer())}
          | {:ranges, (binary() -> [{non_neg_integer(), non_neg_integer()}])}
  @type mask :: {module(), path(), reason :: String.t()}
  @type handle :: {module(), field_path(), namespace :: atom(), reason :: String.t()}

  # The other entries of ADR 0008 (uninitialised memory with its bug id) are added by the
  # issue that defines each packet; the 0x0C0C and 0x1003 addresses and the 0x0C14 and 0x1110 entries are masks.
  @doc "Masks that apply to every replay."
  @spec global() :: [mask()]
  def global,
    do:
      [
        {Proto.Packets.MiscSeedAck, :seed, "session value: the seed is drawn at random per connection"},
        {Proto.Packets.UserClientWrongversionCheckAck, :unused,
         "uninitialised memory (L00-B1): the original never writes this byte, the rebuild sends 0"},
        {Proto.Packets.UserWorldselectAck, :ip,
         "server address: the capture has the LAN address of the original server, the rebuild sends public_host"},
        {Proto.Packets.CharLoginAck, :zone_ip,
         "server address: the capture has the LAN address of the original Zone, the rebuild sends the public_host of the Zone node"},
        {Proto.Packets.CharLoginAck, :zone_port,
         "server address: the Zone node of this topology listens on another port than the capture's"},
        {Proto.Packets.MapLinkotherCmd, :zone_ip,
         "server address: the capture has the LAN address of the original Zone, the rebuild sends the public_host of the Zone node"},
        {Proto.Packets.MapLinkotherCmd, :zone_port,
         "server address: the Zone node of this topology listens on another port than the capture's"},
        {Proto.Packets.MenuServermenuReq, :x,
         "the player's server position at the click: the original's mover lags by its tick phase"},
        {Proto.Packets.MenuServermenuReq, :y,
         "the player's server position at the click: the original's mover lags by its tick phase"},
        {Proto.Packets.CharTutorialPopupReq, :unused,
         "uninitialised memory (P02-B28): the original never writes this byte, the rebuild sends 0"}
      ] ++
        delinfo_masks() ++
        [
          {Proto.Packets.UserLoginworldAck, [:avatars, :kq_date_unused],
           "uninitialised memory (P02-B7): the two bits above the Kingdom Quest date keep old buffer bits, the rebuild sends 0; the mask covers the whole byte, so the seconds are not compared"},
          {Proto.Packets.AvatarCreatesuccAck, [:avatars, :kq_date_unused],
           "uninitialised memory (P02-B7): the two bits above the creation date keep old buffer bits, the rebuild sends 0; the mask covers the whole byte, so the seconds are not compared (the original stores the database time, in capture 37 one second after the request)"}
        ] ++
        card_collection_masks() ++
        [
          {Proto.Packets.BriefinfoChangeweaponCmd, :slot,
           "uninitialised memory (Z18-B10): the original never writes the slot of 0x1C05, the rebuild sends the slot"},
          {Proto.Packets.MapLinkendClientCmd, :unused,
           "uninitialised memory (P02-B2): the original never writes this byte, the rebuild sends 0"},
          {Proto.Packets.ItemRewardinvenopenAck, :stray,
           "uninitialised memory (P02-B3): the original adds one unwritten byte, the rebuild sends 0"},
          {Proto.Packets.ActNoticeCmd, :unused,
           "uninitialised memory (Z09-B54): the original never writes the first byte, the rebuild sends 0"},
          {Proto.Packets.ActSomeonewhisperCmd, :flag,
           "uninitialised memory (P02-B29): the original leaves bits 1 to 7 of the flag as its stack held them, the rebuild sends 0; the mask covers the whole byte, so the GM colour bit is not compared"},
          {Proto.Packets.ActSomeonemovewalkCmd, :moveattr,
           "uninitialised memory (Z02-B2): the original leaves the move attributes as its buffer held them except bit 0, the rebuild sends 0"},
          {Proto.Packets.ActSomeonemoverunCmd, :moveattr,
           "uninitialised memory (Z02-B2): the original leaves the move attributes as its buffer held them except bit 0, the rebuild sends 0"},
          {Proto.Packets.ActSomeoneshoutCmd, :flag,
           "uninitialised memory (P02-B29): the original leaves bits 2 to 7 of the flag as its shared buffer held them, the rebuild sends 0; the mask covers the whole byte, so the GM colour bit is not compared"},
          {Proto.Packets.ActWhispersuccessAck, :item_link_count,
           "uninitialised memory (W04-B4): the original never writes the count of the empty-whisper echo, the rebuild sends 0; the mask covers the count of every 0x200F, which test/whisper_test.exs checks instead"}
        ] ++ item_masks()

  @title_stale "uninitialised memory (no bug id; test/shop_test.exs asserts the rebuild's zeros): a weapon the original creates keeps old stack bytes behind the NUL of its user title (attribute offsets 0x1B to 0x2F) and stores them; the rebuild sends 0"

  defp item_masks,
    do: [
      {Proto.Packets.CharClientItemCmd, {:bits, :flag, 0xFE},
       "uninitialised memory (no bug id; Z12 §6, capture-validation batch 1): the original writes only bit 0 of the flag, bits 1 to 7 keep the shared send buffer; the rebuild sends 0"},
      {Proto.Packets.ItemSellItemInsertCmd, {:from, &Replay.Items.sell_tail/1},
       "uninitialised memory (P02-B16): the original sends a fixed 105 bytes, the bytes behind the item's attribute keep the shared send buffer; the rebuild sends 0"},
      {Proto.Packets.MenuOpenstorageCmd, {:last, 1},
       "uninitialised memory (P02-B17): the original adds one unwritten byte behind the items of a storage page; the rebuild sends 0"},
      {Proto.Packets.ItemSellItemInsertCmd, {:ranges, &Replay.Items.title_stale(&1, 2)}, @title_stale},
      {Proto.Packets.ItemCellchangeCmd, {:ranges, &Replay.Items.title_stale(&1, 4)}, @title_stale},
      {Proto.Packets.ItemEquipchangeCmd, {:ranges, &Replay.Items.title_stale(&1, 3)}, @title_stale}
    ]

  defp card_collection_masks do
    for mod <- [
          Proto.Packets.CharClientCardcollectCmd,
          Proto.Packets.CharClientCardcollectBookmarkCmd,
          Proto.Packets.CharClientCardcollectRewardCmd
        ] do
      {mod, :chrregnum,
       "uninitialised memory (Z18-B19): the original never writes the character number of the card packets, the rebuild sends 0"}
    end
  end

  defp delinfo_masks do
    for field <- [:month, :day, :hour, :min] do
      {Proto.Packets.UserLoginworldAck, [:avatars, :delinfo, field],
       "uninitialised memory (P02-B1): the original writes only the first delinfo byte of a character that is not deleted, the rebuild sends 0"}
    end
  end

  # Handles (identifiers, object handles) are added by the issue that defines each packet; the login token, the world
  # key (0x0C0C / 0x0C0F) and the 0x0C14 session handle are handles. Item keys have no entry (no client packet carries
  # one), the buy-back handle of 0x305C neither (it counts from 0 in sale order and is compared exactly).
  @doc "Handles that apply to every replay."
  @spec handles() :: [handle()]
  def handles,
    do:
      [
        {Proto.Packets.UserWillWorldSelectAck, :otp, :login_token,
         "session value: the login token is drawn at random per request"},
        {Proto.Packets.UserWorldselectAck, :validate, :world_key,
         "session value: the key is drawn at random per select and the client sends it back in 0x0C0F; on a refusal the original sends uninitialised memory (P02-B23), the rebuild sends 0"},
        {Proto.Packets.UserLoginworldReq, :validate, :world_key, "session value: the key of 0x0C0C"},
        {Proto.Packets.UserLoginWithOtpReq, :otp, :login_token,
         "session value: the client sends back the token of 0x0C34"},
        {Proto.Packets.UserLoginworldAck, :worldmanager, :wm_session,
         "session handle: the original takes it from its session pool, the rebuild counts per world"},
        {Proto.Packets.AvatarCreatesuccAck, [:avatars, :chrregnum], :character,
         "identifier: the character number comes from the database sequence"},
        {Proto.Packets.MapLoginReq, :wm_handle, :wm_session,
         "session handle: the client sends back the handle of 0x0C14"},
        {Proto.Packets.MapLoginAck, :handle, :object, "object handle: the map instance gives the next free handle"},
        {Proto.Packets.MapLinkotherCmd, :wm_handle, :wm_session,
         "session handle: the handle of 0x0C14, sent back in the next 0x1801"},
        {Proto.Packets.ActNpcclickCmd, :npc_handle, :object,
         "object handle: the client sends back a handle it was shown"},
        {Proto.Packets.MenuServermenuReq, :npc_handle, :object, "object handle: the NPC the menu belongs to"},
        {Proto.Packets.MenuShopopentableWeaponCmd, :npc_handle, :object,
         "object handle: the NPC the shop window belongs to"},
        {Proto.Packets.MenuShopopentableSkillCmd, :npc_handle, :object,
         "object handle: the NPC the shop window belongs to"},
        {Proto.Packets.MenuShopopentableItemCmd, :npc_handle, :object,
         "object handle: the NPC the shop window belongs to"}
      ] ++ brief_handles() ++ sight_handles() ++ ground_item_handles()

  defp ground_item_handles,
    do: [
      {Proto.Packets.BriefinfoDropeditemCmd, :handle, :object,
       "object handle: the map instance gives a ground item the next free handle"},
      {Proto.Packets.BriefinfoDropeditemCmd, :drop_mob_handle, :object,
       "object handle: the player or mob that dropped the item"},
      {Proto.Packets.BriefinfoItemonfieldCmd, [:items, :handle], :object,
       "object handle: the ground items in sight at map entry"},
      {Proto.Packets.BriefinfoItemonfieldCmd, [:items, :drop_mob_handle], :object,
       "object handle: the player or mob that dropped the item"},
      {Proto.Packets.ItemPickReq, :handle, :object,
       "object handle: the client sends back the handle of a ground item it was shown"},
      {Proto.Packets.ItemPickAck, :handle, :object,
       "object handle: the ground item of a refused pick-up (0x34B); 0xFFFF in every other answer"}
    ]

  defp sight_handles,
    do: [
      {Proto.Packets.BriefinfoMobCmd, [:mobs, :handle], :object, "object handle: the map instance places its NPCs"},
      {Proto.Packets.BriefinfoRegenmobCmd, :handle, :object, "object handle: the map instance places its NPCs"},
      {Proto.Packets.BriefinfoLogincharacterCmd, :handle, :object,
       "object handle: the handle of 0x1802 of the other player"},
      {Proto.Packets.BriefinfoCharacterCmd, [:chars, :handle], :object,
       "object handle: the handles of 0x1802 of the players in sight"},
      {Proto.Packets.BriefinfoBriefinfodeleteCmd, :handle, :object, "object handle: the object that left sight"},
      {Proto.Packets.MapLogoutCmd, :handle, :object, "object handle: the player that left the map"},
      {Proto.Packets.BriefinfoInformCmd, :my_handle, :object,
       "object handle: the client sends its own handle of 0x1802"},
      {Proto.Packets.BriefinfoInformCmd, :handle, :object,
       "object handle: the client sends back a handle it was shown"},
      {Proto.Packets.ActSomeonemovewalkCmd, :handle, :object, "object handle: the object that walks"},
      {Proto.Packets.ActSomeonemoverunCmd, :handle, :object, "object handle: the object that runs"},
      {Proto.Packets.ActSomeonestopCmd, :handle, :object, "object handle: the object that stopped"},
      {Proto.Packets.ActSomeonechatCmd, :handle, :object, "object handle: the speaker"},
      {Proto.Packets.ActSomeoneemoticonCmd, :handle, :object, "object handle: the player that plays the emote"},
      {Proto.Packets.ActSomeoneemoticonstopCmd, :handle, :object, "object handle: the player whose emote stopped"},
      {Proto.Packets.ActSomeeonejumpCmd, :handle, :object, "object handle: the player that jumps"},
      {Proto.Packets.ActSomeonechangemodeCmd, :handle, :object, "object handle: the player that changed its stance"},
      {Proto.Packets.BatAbstateresetCmd, :handle, :object, "object handle: the GM whose hide ended"},
      {Proto.Packets.SoulstoneHpSomeoneuseCmd, :player, :object, "object handle: the player that used an HP stone"},
      {Proto.Packets.SoulstoneSpSomeoneuseCmd, :player, :object, "object handle: the player that used an SP stone"}
    ]

  defp brief_handles do
    for mod <- [
          Proto.Packets.BriefinfoUnequipCmd,
          Proto.Packets.BriefinfoChangedecorateCmd,
          Proto.Packets.BriefinfoChangeupgradeCmd,
          Proto.Packets.BriefinfoChangeweaponCmd
        ] do
      {mod, :handle, :object, "object handle: the player's own handle of 0x1802"}
    end
  end

  @doc "The server packets whose field is the map name a connection is on."
  @spec map_names() :: [{module(), field_path()}]
  def map_names, do: [{Proto.Packets.CharClientBaseCmd, :map}]

  @doc """
  Raises `ArgumentError` for an empty reason, a malformed path or a first path element that is not a field of the
  packet; a handle path must be a field path.
  """
  @spec validate!([mask() | handle()]) :: :ok
  def validate!(entries) do
    Enum.each(entries, fn entry ->
      {mod, path, reason} = {elem(entry, 0), elem(entry, 1), elem(entry, tuple_size(entry) - 1)}

      if not (is_binary(reason) and reason != ""),
        do: raise(ArgumentError, "mask or handle #{inspect(mod)} #{inspect(path)} needs a reason")

      if tuple_size(entry) == 4 and is_tuple(path),
        do: raise(ArgumentError, "#{inspect(mod)} #{inspect(path)}: a handle path is a field path")

      check_path!(mod, path)
    end)
  end

  defp check_path!(mod, {:bits, path, mask}) when is_integer(mask) and mask in 1..255 and not is_tuple(path),
    do: check_path!(mod, path)

  defp check_path!(_mod, {:last, n}) when is_integer(n) and n > 0, do: :ok
  defp check_path!(_mod, {:from, fun}) when is_function(fun, 1), do: :ok
  defp check_path!(_mod, {:ranges, fun}) when is_function(fun, 1), do: :ok

  defp check_path!(mod, path) when is_atom(path) or (is_list(path) and path != []) do
    [name | _] = List.wrap(path)

    if not List.keymember?(mod.__packet__().layout, name, 0),
      do: raise(ArgumentError, "#{inspect(mod)} has no field #{inspect(name)}")

    :ok
  end

  defp check_path!(mod, path), do: raise(ArgumentError, "#{inspect(mod)}: malformed path #{inspect(path)}")

  @doc "The `{offset, size}` byte ranges of a path in a payload (several for a path through an array)."
  @spec ranges(module(), path(), binary()) :: [{non_neg_integer(), non_neg_integer()}]
  def ranges(_mod, {:last, n}, payload), do: [{max(byte_size(payload) - n, 0), min(n, byte_size(payload))}]

  def ranges(_mod, {:from, fun}, payload) do
    off = min(fun.(payload), byte_size(payload))
    [{off, byte_size(payload) - off}]
  end

  def ranges(_mod, {:ranges, fun}, payload) do
    for {off, size} <- fun.(payload), off < byte_size(payload), do: {off, min(size, byte_size(payload) - off)}
  end

  def ranges(mod, {:bits, path, _mask}, payload), do: ranges(mod, path, payload)
  def ranges(mod, path, payload), do: walk(mod, List.wrap(path), payload, 0)

  @doc "The payload with the bytes (or, for `{:bits, path, mask}`, the bits) of the path set to 0."
  @spec zero(module(), path(), binary()) :: binary()
  def zero(mod, {:bits, _path, mask} = path, payload) do
    for {off, size} <- ranges(mod, path, payload), reduce: payload do
      acc ->
        if size != 1, do: raise(ArgumentError, "#{inspect(mod)} #{inspect(path)}: bits need a one-byte field")
        <<pre::binary-size(^off), byte, post::binary>> = acc
        <<pre::binary, band(byte, bxor(mask, 0xFF)), post::binary>>
    end
  end

  def zero(mod, path, payload) do
    for {off, size} <- ranges(mod, path, payload), reduce: payload do
      acc ->
        <<pre::binary-size(^off), _::binary-size(^size), post::binary>> = acc
        pre <> :binary.copy(<<0>>, size) <> post
    end
  end

  defp walk(mod, [name | rest], payload, base) do
    {^name, off, size, sub} =
      List.keyfind(mod.__packet__().layout, name, 0) ||
        raise ArgumentError, "#{inspect(mod)} has no field #{inspect(name)}"

    at = base + off

    case {rest, sub} do
      {[], {:array, _elem, _count_bytes}} ->
        [{at, byte_size(payload) - at}]

      {[], _} ->
        [{at, size}]

      {_, {:array, elem, count_bytes}} ->
        elem_size = elem.__packet__().size
        first = at + count_bytes

        for i <- 0..(div(byte_size(payload) - first, elem_size) - 1)//1,
            r <- walk(elem, rest, payload, first + i * elem_size),
            do: r

      {_, nested} when is_atom(nested) and not is_nil(nested) ->
        walk(nested, rest, payload, at)

      {_, nil} ->
        raise ArgumentError, "#{inspect(mod)} field #{inspect(name)} is a scalar, path continues with #{inspect(rest)}"
    end
  end
end
