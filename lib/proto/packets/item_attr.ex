defmodule Proto.Packets.ItemAttr do
  @moduledoc """
  The attribute of an item instance: the bytes behind the item ID of an item record (`0x1047`, `0x3C08`, the
  `{itemid, attr}` of the client packets), one struct per group of item classes, and its stored form (ADR 0015).

  The wire layout depends only on the item class (`GameData.ItemInfo`). `decode/2` takes exactly one attribute;
  `encode/1` writes it back, with zeros behind the NUL of a text (the original leaves stale bytes behind the
  weapon's `user_title`). The 1-byte attribute of skill scrolls, licences and coins is never written by the
  original (D07-B14); we write 0 and ignore it on decode.

  An end time on the wire is server-local wall-clock time (`ShineDateTime`); this module works with that
  `NaiveDateTime` and the caller converts (`expires_at` is UTC, the wire shows `Clock.local_time/1` of it).

  The stored form (`to_stored/1`) is the lot, the upgrade and the end time as columns plus a map of every other
  field that differs from the class's default, with JSON values. `from_stored/2` inverts it.
  """

  import Bitwise

  alias __MODULE__.Amount
  alias __MODULE__.Amulet
  alias __MODULE__.Armor
  alias __MODULE__.BindItem
  alias __MODULE__.Capsule
  alias __MODULE__.ClosedCard
  alias __MODULE__.Costume
  alias __MODULE__.Decoration
  alias __MODULE__.Furniture
  alias __MODULE__.ItemChest
  alias __MODULE__.Lot
  alias __MODULE__.None
  alias __MODULE__.OpenCard
  alias __MODULE__.Pet
  alias __MODULE__.Riding
  alias __MODULE__.Timed
  alias __MODULE__.Weapon

  @type class ::
          :bytelot
          | :wordlot
          | :dwrdlot
          | :questitem
          | :amulet
          | :weapon
          | :armor
          | :shield
          | :boot
          | :furniture
          | :decoration
          | :skillscroll
          | :recallscroll
          | :binditem
          | :upsource
          | :itemchest
          | :wtlicence
          | :kq
          | :houseskin
          | :upred
          | :upblue
          | :kqstep
          | :feed
          | :riding
          | :amount
          | :upgold
          | :cosweapon
          | :actionitem
          | :gbcoin
          | :capsule
          | :closedcard
          | :opencard
          | :money
          | :noeffect
          | :enchant
          | :activeskill
          | :pup
          | :cosshield
          | :bracelet

  @type t ::
          Lot.t()
          | Amount.t()
          | Timed.t()
          | Costume.t()
          | Amulet.t()
          | Weapon.t()
          | Armor.t()
          | Furniture.t()
          | Decoration.t()
          | BindItem.t()
          | ItemChest.t()
          | Riding.t()
          | Capsule.t()
          | ClosedCard.t()
          | OpenCard.t()
          | Pet.t()
          | None.t()

  @type end_time :: :not_started | :never | NaiveDateTime.t()
  @type option :: {type :: 0..0xFF, value :: 0..0xFFFF}

  @type stored :: %{
          lot: pos_integer(),
          upgrade: 0..255,
          end_time: NaiveDateTime.t() | nil,
          attributes: %{optional(String.t()) => term()}
        }

  @never 0x76BBECFF

  # Layout entries in wire order. Simple entries carry their default:
  #   {:uint, field, bits, default} | {:bool32, field} | {:end_time, field} | {:text, field, size}
  #   | {:raw, field, size} | {:tuples, field, [bits], default}
  # Compound entries:
  #   :options (option_flag, options) | :portals (portals) | :chest (flag, contents)
  #   | :ride (ride_num, during_riding) | {:pad, size} (no field)
  @options :options
  @refine [{:uint, :upgrade, 8, 0}, {:uint, :strengthen, 8, 0}, {:uint, :upgrade_fail_count, 8, 0}]
  @armor @refine ++
           [{:bool32, :bound}, {:end_time, :end_time}, {:uint, :random_option_changed_count, 8, 0}, @options]
  @bracelet [{:end_time, :end_time}, {:bool32, :bound}] ++
              @refine ++ [{:uint, :random_option_changed_count, 8, 0}, @options]

  @weapon @refine ++
            [
              {:bool32, :bound},
              {:tuples, :mob_kills, [16, 32], List.duplicate({0xFFFF, 0}, 3)},
              {:uint, :title_mob_id, 16, 0xFFFF},
              {:text, :user_title, 21},
              {:tuples, :gem_sockets, [16, 8], List.duplicate({0xFFFF, 0xFF}, 3)},
              {:uint, :max_socket_count, 8, 0},
              {:uint, :created_socket_count, 8, 0},
              {:end_time, :end_time},
              {:uint, :random_option_changed_count, 8, 0},
              @options
            ]

  @amulet [{:end_time, :end_time}, {:bool32, :bound}] ++
            @refine ++
            [{:raw, :upgrade_option, 25}, {:uint, :random_option_changed_count, 8, 0}, @options]

  @furniture [
    {:uint, :flag, 8, 0},
    {:uint, :furniture_id, 16, 0},
    {:end_time, :end_time},
    {:uint, :loc_x, 32, 0},
    {:uint, :loc_y, 32, 0},
    {:uint, :loc_z, 32, 0},
    {:uint, :direct, 32, 0},
    {:uint, :endure_end_time, 32, 0},
    {:uint, :endure_grade, 8, 0},
    {:uint, :reward_money, 64, 0}
  ]

  @riding [
    {:uint, :hungry_point, 16, 0},
    {:end_time, :end_time},
    :ride,
    {:bool32, :bound},
    {:uint, :hp, 32, 0},
    {:uint, :grade, 8, 0},
    {:uint, :rare_fail_count, 16, 0}
  ]

  @layouts %{
    bytelot: {Lot, [{:uint, :lot, 8, 1}]},
    recallscroll: {Lot, [{:uint, :lot, 8, 1}]},
    upsource: {Lot, [{:uint, :lot, 8, 1}]},
    upred: {Lot, [{:uint, :lot, 8, 1}]},
    upblue: {Lot, [{:uint, :lot, 8, 1}]},
    feed: {Lot, [{:uint, :lot, 8, 1}]},
    upgold: {Lot, [{:uint, :lot, 8, 1}]},
    noeffect: {Lot, [{:uint, :lot, 8, 1}]},
    enchant: {Lot, [{:uint, :lot, 8, 1}]},
    wordlot: {Lot, [{:uint, :lot, 16, 1}]},
    questitem: {Lot, [{:uint, :lot, 16, 1}]},
    kqstep: {Lot, [{:uint, :lot, 16, 1}]},
    activeskill: {Lot, [{:uint, :lot, 16, 1}]},
    dwrdlot: {Lot, [{:uint, :lot, 32, 1}]},
    amount: {Amount, [{:uint, :amount, 32, 0}]},
    houseskin: {Timed, [{:end_time, :end_time}]},
    actionitem: {Timed, [{:end_time, :end_time}]},
    cosweapon: {Costume, [{:uint, :charged, 32, 0}]},
    cosshield: {Costume, [{:uint, :charged, 32, 0}]},
    amulet: {Amulet, @amulet},
    weapon: {Weapon, @weapon},
    armor: {Armor, @armor},
    shield: {Armor, @armor},
    boot: {Armor, @armor},
    bracelet: {Armor, @bracelet},
    furniture: {Furniture, @furniture},
    decoration: {Decoration, [{:end_time, :end_time}, {:bool32, :bound}]},
    binditem: {BindItem, [:portals]},
    itemchest: {ItemChest, [:chest]},
    riding: {Riding, @riding},
    capsule: {Capsule, [{:uint, :content, 64, 0}, {:uint, :usable_time, 32, 0}]},
    closedcard:
      {ClosedCard,
       [{:uint, :serial_number, 32, 0}, {:uint, :card_id, 16, 0}, {:uint, :star, 8, 0}, {:uint, :group, 16, 0}]},
    opencard: {OpenCard, [{:uint, :serial_number, 32, 0}, {:uint, :star, 8, 0}]},
    pup: {Pet, [{:uint, :pet_reg_num, 32, 0}, {:uint, :pet_id, 32, 0}, {:text, :name, 17}, {:uint, :summoning, 8, 0}]},
    skillscroll: {None, [{:pad, 1}]},
    wtlicence: {None, [{:pad, 1}]},
    gbcoin: {None, [{:pad, 1}]},
    kq: {None, []},
    money: {None, []}
  }

  @max_options 8
  @max_portals 10
  @max_contents 8

  @doc """
  The largest lot the wire field of a class holds (255, 65,535 or 4,294,967,295); `:error` for a class without a
  lot. This is not `MaxLot`, the game's limit for one item, which is in `GameData.ItemInfo` and lies below it.
  """
  @spec max_wire_lot(class()) :: {:ok, pos_integer()} | :error
  def max_wire_lot(class) do
    case Map.fetch(@layouts, class) do
      {:ok, {Lot, [{:uint, :lot, bits, _default}]}} -> {:ok, (1 <<< bits) - 1}
      _other -> :error
    end
  end

  @doc "The classes, in no particular order."
  @spec classes() :: [class()]
  def classes, do: Map.keys(@layouts)

  @doc "The default attribute of a class: the attribute of a fresh instance (lot 1, no options, end time not started)."
  @spec default(class()) :: t()
  def default(class) do
    {module, layout} = Map.fetch!(@layouts, class)
    struct!(module, [{:class, class} | Enum.flat_map(layout, &entry_default/1)])
  end

  defp entry_default({:uint, field, _bits, default}), do: [{field, default}]
  defp entry_default({:bool32, field}), do: [{field, false}]
  defp entry_default({:end_time, field}), do: [{field, :not_started}]
  defp entry_default({:text, field, _size}), do: [{field, ""}]
  defp entry_default({:raw, field, size}), do: [{field, <<0::size(size * 8)>>}]
  defp entry_default({:tuples, field, _bits, default}), do: [{field, default}]
  defp entry_default(:options), do: [option_flag: 0, options: []]
  defp entry_default(:portals), do: [portals: []]
  defp entry_default(:chest), do: [flag: 0, contents: []]
  defp entry_default(:ride), do: [ride_num: 0, during_riding: false]
  defp entry_default({:pad, _size}), do: []

  @doc "Decodes the attribute of an item of the class. The binary must be exactly one attribute; any other size is `:error`."
  @spec decode(class(), binary()) :: {:ok, t()} | :error
  def decode(class, binary) when is_binary(binary) do
    case Map.fetch(@layouts, class) do
      {:ok, {module, layout}} ->
        with {:ok, fields} <- decode_entries(layout, binary, []),
             do: {:ok, struct!(module, [{:class, class} | fields])}

      :error ->
        :error
    end
  end

  defp decode_entries([], <<>>, acc), do: {:ok, acc}
  defp decode_entries([], _rest, _acc), do: :error

  defp decode_entries([entry | layout], binary, acc) do
    case decode_entry(entry, binary) do
      {:ok, fields, rest} -> decode_entries(layout, rest, fields ++ acc)
      :error -> :error
    end
  end

  defp decode_entry({:uint, field, bits, _default}, binary) do
    case binary do
      <<v::little-size(^bits), rest::binary>> -> {:ok, [{field, v}], rest}
      _short -> :error
    end
  end

  defp decode_entry({:bool32, field}, binary) do
    case binary do
      <<0::little-32, rest::binary>> -> {:ok, [{field, false}], rest}
      <<1::little-32, rest::binary>> -> {:ok, [{field, true}], rest}
      _other -> :error
    end
  end

  defp decode_entry({:end_time, field}, binary) do
    with <<v::little-32, rest::binary>> <- binary,
         {:ok, time} <- decode_time(v) do
      {:ok, [{field, time}], rest}
    else
      _other -> :error
    end
  end

  defp decode_entry({:text, field, size}, binary) do
    case binary do
      <<text::binary-size(^size), rest::binary>> -> {:ok, [{field, hd(:binary.split(text, <<0>>))}], rest}
      _short -> :error
    end
  end

  defp decode_entry({:raw, field, size}, binary) do
    case binary do
      <<raw::binary-size(^size), rest::binary>> -> {:ok, [{field, raw}], rest}
      _short -> :error
    end
  end

  defp decode_entry({:tuples, field, bits, default}, binary) do
    case decode_list(binary, length(default), &decode_tuple(&1, bits, [])) do
      {:ok, list, rest} -> {:ok, [{field, list}], rest}
      :error -> :error
    end
  end

  defp decode_entry(:options, <<byte, rest::binary>>) when byte >>> 1 <= @max_options do
    case decode_list(rest, byte >>> 1, &decode_tuple(&1, [8, 16], [])) do
      {:ok, options, rest} -> {:ok, [option_flag: byte &&& 1, options: options], rest}
      :error -> :error
    end
  end

  defp decode_entry(:portals, <<count, rest::binary>>) when count <= @max_portals do
    case decode_list(rest, count, &decode_tuple(&1, [16, 32, 32], [])) do
      {:ok, portals, rest} -> {:ok, [portals: portals], rest}
      :error -> :error
    end
  end

  defp decode_entry(:chest, <<byte, rest::binary>>) when (byte &&& 0x0F) <= @max_contents do
    decoder = fn
      <<v::little-64, rest::binary>> -> {:ok, v, rest}
      _short -> :error
    end

    case decode_list(rest, byte &&& 0x0F, decoder) do
      {:ok, contents, rest} -> {:ok, [flag: byte >>> 4, contents: contents], rest}
      :error -> :error
    end
  end

  defp decode_entry(:ride, <<v::little-16, rest::binary>>),
    do: {:ok, [ride_num: v &&& 0x7FFF, during_riding: v >>> 15 == 1], rest}

  defp decode_entry({:pad, size}, binary) do
    case binary do
      <<_pad::binary-size(^size), rest::binary>> -> {:ok, [], rest}
      _short -> :error
    end
  end

  defp decode_entry(_entry, _binary), do: :error

  defp decode_list(binary, 0, _decoder), do: {:ok, [], binary}

  defp decode_list(binary, count, decoder) do
    with {:ok, value, rest} <- decoder.(binary),
         {:ok, values, rest} <- decode_list(rest, count - 1, decoder) do
      {:ok, [value | values], rest}
    end
  end

  defp decode_tuple(binary, [], acc), do: {:ok, acc |> Enum.reverse() |> List.to_tuple(), binary}

  defp decode_tuple(binary, [bits | more], acc) do
    case binary do
      <<v::little-size(^bits), rest::binary>> -> decode_tuple(rest, more, [v | acc])
      _short -> :error
    end
  end

  defp decode_time(0), do: {:ok, :not_started}
  defp decode_time(@never), do: {:ok, :never}

  defp decode_time(v) do
    case NaiveDateTime.new(2000 + (v &&& 0xFF), v >>> 8 &&& 0x1F, v >>> 13 &&& 0x3F, v >>> 19 &&& 0x3F, v >>> 25, 0) do
      {:ok, time} -> {:ok, time}
      {:error, _reason} -> :error
    end
  end

  @doc """
  Encodes an attribute to its wire bytes. A value of a single-number field of the layout (`lot`, `upgrade`, `amount`,
  …, the `uint` fields) too big for its field is `{:error, :out_of_range}` and is never cut: a lot above
  `max_wire_lot/1` of its class, for example. The option and portal tuples, the chest flag, `ride_num` and the year
  of an end time are not checked here.
  """
  @spec encode(t()) :: {:ok, binary()} | {:error, :out_of_range}
  def encode(%{class: class} = attr) do
    {_module, layout} = Map.fetch!(@layouts, class)

    if Enum.all?(layout, &in_range?(&1, attr)),
      do: {:ok, for(entry <- layout, into: <<>>, do: encode_entry(entry, attr))},
      else: {:error, :out_of_range}
  end

  defp in_range?({:uint, field, bits, _default}, attr) do
    value = Map.fetch!(attr, field)
    is_integer(value) and value >= 0 and value < 1 <<< bits
  end

  defp in_range?(_entry, _attr), do: true

  defp encode_entry({:uint, field, bits, _default}, attr), do: <<Map.fetch!(attr, field)::little-size(bits)>>
  defp encode_entry({:bool32, field}, attr), do: <<if(Map.fetch!(attr, field), do: 1, else: 0)::little-32>>
  defp encode_entry({:end_time, field}, attr), do: <<encode_time(Map.fetch!(attr, field))::little-32>>
  defp encode_entry({:text, field, size}, attr), do: pad(Map.fetch!(attr, field), size)
  defp encode_entry({:raw, field, _size}, attr), do: Map.fetch!(attr, field)

  defp encode_entry({:tuples, field, bits, _default}, attr),
    do: for(tuple <- Map.fetch!(attr, field), into: <<>>, do: encode_tuple(tuple, bits))

  defp encode_entry(:options, attr) do
    options = for option <- attr.options, into: <<>>, do: encode_tuple(option, [8, 16])
    <<length(attr.options) <<< 1 ||| attr.option_flag, options::binary>>
  end

  defp encode_entry(:portals, attr) do
    portals = for portal <- attr.portals, into: <<>>, do: encode_tuple(portal, [16, 32, 32])
    <<length(attr.portals), portals::binary>>
  end

  defp encode_entry(:chest, attr) do
    contents = for content <- attr.contents, into: <<>>, do: <<content::little-64>>
    <<attr.flag <<< 4 ||| length(attr.contents), contents::binary>>
  end

  defp encode_entry(:ride, attr),
    do: <<attr.ride_num ||| if(attr.during_riding, do: 0x8000, else: 0)::little-16>>

  defp encode_entry({:pad, size}, _attr), do: <<0::size(size * 8)>>

  defp encode_tuple(tuple, bits) do
    tuple
    |> Tuple.to_list()
    |> Enum.zip(bits)
    |> Enum.map_join(fn {v, b} -> <<v::little-size(b)>> end)
  end

  defp encode_time(:not_started), do: 0
  defp encode_time(:never), do: @never

  defp encode_time(%NaiveDateTime{} = t),
    do: t.year - 2000 ||| t.month <<< 8 ||| t.day <<< 13 ||| t.hour <<< 19 ||| t.minute <<< 25

  defp pad(text, size), do: <<text::binary, 0::size((size - byte_size(text)) * 8)>>

  @doc """
  The `{itemid, attr}` of the client packets: the item ID (u16) followed by the encoded attribute; the refusal of
  `encode/1` otherwise.
  """
  @spec item(0..0xFFFF, t()) :: {:ok, binary()} | {:error, :out_of_range}
  def item(item_id, attr) do
    with {:ok, bytes} <- encode(attr), do: {:ok, <<item_id::little-16, bytes::binary>>}
  end

  @doc """
  The stored form: `lot` (the lot of a `Lot`, at least 1; 1 otherwise), `upgrade` (0 without the field), `end_time`
  (a date-time end time, else `nil`) and `attributes`, one entry per other field that differs from the default, with
  JSON values (`"end_time" => "never"` for an end time that never comes).
  """
  @spec to_stored(t()) :: stored()
  def to_stored(%{class: class} = attr) do
    default = default(class)

    attributes =
      for {field, kind, _name} <- kinds(class),
          field not in [:upgrade, :end_time] and not (field == :lot and is_struct(attr, Lot)),
          (value = Map.fetch!(attr, field)) != Map.fetch!(default, field),
          into: %{},
          do: {Atom.to_string(field), to_json(kind, value)}

    attributes = if Map.get(attr, :end_time) == :never, do: Map.put(attributes, "end_time", "never"), else: attributes

    %{
      lot: if(is_struct(attr, Lot), do: max(attr.lot, 1), else: 1),
      upgrade: Map.get(attr, :upgrade, 0),
      end_time: if(is_struct(Map.get(attr, :end_time), NaiveDateTime), do: attr.end_time, else: nil),
      attributes: attributes
    }
  end

  @doc """
  The attribute of a stored form: the class's default with the columns where the struct has the field, then every
  attribute. An unknown key or a value of the wrong shape is `:error`.
  """
  @spec from_stored(class(), stored()) :: {:ok, t()} | :error
  def from_stored(class, %{lot: lot, upgrade: upgrade, end_time: end_time, attributes: attributes}) do
    with true <- Map.has_key?(@layouts, class),
         attr = default(class),
         {:ok, attr} <- put_columns(attr, lot, upgrade, end_time, attributes),
         {:ok, attr} <- put_attributes(attr, kinds(class), Map.delete(attributes, "end_time")) do
      {:ok, attr}
    else
      _other -> :error
    end
  end

  defp put_columns(attr, lot, upgrade, end_time, attributes) do
    attr = if is_struct(attr, Lot), do: %{attr | lot: lot}, else: attr
    attr = if Map.has_key?(attr, :upgrade), do: %{attr | upgrade: upgrade}, else: attr

    case {Map.has_key?(attr, :end_time), end_time, Map.fetch(attributes, "end_time")} do
      {false, _end_time, :error} -> {:ok, attr}
      {false, _end_time, {:ok, _value}} -> :error
      {true, nil, :error} -> {:ok, %{attr | end_time: :not_started}}
      {true, nil, {:ok, "never"}} -> {:ok, %{attr | end_time: :never}}
      {true, %NaiveDateTime{} = t, :error} -> {:ok, %{attr | end_time: t}}
      {true, _end_time, _value} -> :error
    end
  end

  defp put_attributes(attr, kinds, attributes) do
    Enum.reduce_while(attributes, {:ok, attr}, fn {key, json}, {:ok, attr} ->
      with {field, kind, _name} when field not in [:upgrade, :end_time] <- List.keyfind(kinds, key, 2),
           false <- field == :lot and is_struct(attr, Lot),
           {:ok, value} <- from_json(kind, json) do
        {:cont, {:ok, Map.put(attr, field, value)}}
      else
        _other -> {:halt, :error}
      end
    end)
  end

  # {field, kind, name}: the stored fields of a class and the kind of their values
  defp kinds(class) do
    {_module, layout} = Map.fetch!(@layouts, class)
    Enum.flat_map(layout, &entry_kinds/1)
  end

  defp entry_kinds({:uint, field, bits, _default}), do: [{field, {:int, (1 <<< bits) - 1}, Atom.to_string(field)}]
  defp entry_kinds({:bool32, field}), do: [{field, :bool, Atom.to_string(field)}]
  defp entry_kinds({:end_time, field}), do: [{field, :end_time, Atom.to_string(field)}]
  defp entry_kinds({:text, field, size}), do: [{field, {:text, size}, Atom.to_string(field)}]
  defp entry_kinds({:raw, field, size}), do: [{field, {:raw, size}, Atom.to_string(field)}]

  defp entry_kinds({:tuples, field, bits, default}),
    do: [{field, {:tuples, length(default)..length(default)//1, bits}, Atom.to_string(field)}]

  defp entry_kinds(:options),
    do: [{:option_flag, {:int, 1}, "option_flag"}, {:options, {:tuples, 0..@max_options//1, [8, 16]}, "options"}]

  defp entry_kinds(:portals), do: [{:portals, {:tuples, 0..@max_portals//1, [16, 32, 32]}, "portals"}]

  defp entry_kinds(:chest),
    do: [{:flag, {:int, 0x0F}, "flag"}, {:contents, {:ints, @max_contents, (1 <<< 64) - 1}, "contents"}]

  defp entry_kinds(:ride), do: [{:ride_num, {:int, 0x7FFF}, "ride_num"}, {:during_riding, :bool, "during_riding"}]
  defp entry_kinds({:pad, _size}), do: []

  defp to_json({:text, _size}, value), do: Base.encode16(value, case: :lower)
  defp to_json({:raw, _size}, value), do: Base.encode16(value, case: :lower)
  defp to_json({:tuples, _counts, _bits}, value), do: Enum.map(value, &Tuple.to_list/1)
  defp to_json(_kind, value), do: value

  defp from_json({:int, max}, v) when is_integer(v) and v >= 0 and v <= max, do: {:ok, v}
  defp from_json(:bool, v) when is_boolean(v), do: {:ok, v}

  defp from_json({:text, size}, v) when is_binary(v) do
    case Base.decode16(v, case: :lower) do
      {:ok, text} when byte_size(text) <= size ->
        if :binary.match(text, <<0>>) == :nomatch, do: {:ok, text}, else: :error

      _other ->
        :error
    end
  end

  defp from_json({:raw, size}, v) when is_binary(v) do
    case Base.decode16(v, case: :lower) do
      {:ok, raw} when byte_size(raw) == size -> {:ok, raw}
      _other -> :error
    end
  end

  defp from_json({:tuples, counts, bits}, v) when is_list(v) do
    if length(v) in counts and Enum.all?(v, &tuple_json?(&1, bits)),
      do: {:ok, Enum.map(v, &List.to_tuple/1)},
      else: :error
  end

  defp from_json({:ints, max_count, max}, v) when is_list(v) do
    if length(v) <= max_count and Enum.all?(v, &(is_integer(&1) and &1 >= 0 and &1 <= max)),
      do: {:ok, v},
      else: :error
  end

  defp from_json(_kind, _v), do: :error

  defp tuple_json?(values, bits) when is_list(values) and length(values) == length(bits) do
    values |> Enum.zip(bits) |> Enum.all?(fn {v, b} -> is_integer(v) and v >= 0 and v < 1 <<< b end)
  end

  defp tuple_json?(_values, _bits), do: false
end

defmodule Proto.Packets.ItemAttr.Lot do
  @moduledoc "The attribute of a stackable item: its lot (u8, u16 or u32 by class)."
  @enforce_keys [:class, :lot]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: Proto.Packets.ItemAttr.class(), lot: non_neg_integer()}
end

defmodule Proto.Packets.ItemAttr.Amount do
  @moduledoc "The attribute of an amount item (class `amount`)."
  @enforce_keys [:class, :amount]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :amount, amount: non_neg_integer()}
end

defmodule Proto.Packets.ItemAttr.Timed do
  @moduledoc "The attribute of a house skin or an action item: its end time."
  @enforce_keys [:class, :end_time]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :houseskin | :actionitem, end_time: Proto.Packets.ItemAttr.end_time()}
end

defmodule Proto.Packets.ItemAttr.Costume do
  @moduledoc "The attribute of a costume weapon or shield (official `CostumCharged`)."
  @enforce_keys [:class, :charged]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :cosweapon | :cosshield, charged: non_neg_integer()}
end

defmodule Proto.Packets.ItemAttr.Amulet do
  @moduledoc "The attribute of an amulet."
  @enforce_keys [
    :class,
    :end_time,
    :bound,
    :upgrade,
    :strengthen,
    :upgrade_fail_count,
    :upgrade_option,
    :random_option_changed_count,
    :option_flag,
    :options
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :amulet,
          end_time: Proto.Packets.ItemAttr.end_time(),
          bound: boolean(),
          upgrade: 0..255,
          strengthen: 0..255,
          upgrade_fail_count: 0..255,
          upgrade_option: binary(),
          random_option_changed_count: 0..255,
          option_flag: 0..1,
          options: [Proto.Packets.ItemAttr.option()]
        }
end

defmodule Proto.Packets.ItemAttr.Weapon do
  @moduledoc "The attribute of a weapon."
  @enforce_keys [
    :class,
    :upgrade,
    :strengthen,
    :upgrade_fail_count,
    :bound,
    :mob_kills,
    :title_mob_id,
    :user_title,
    :gem_sockets,
    :max_socket_count,
    :created_socket_count,
    :end_time,
    :random_option_changed_count,
    :option_flag,
    :options
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :weapon,
          upgrade: 0..255,
          strengthen: 0..255,
          upgrade_fail_count: 0..255,
          bound: boolean(),
          mob_kills: [{monster :: 0..0xFFFF, kills :: non_neg_integer()}],
          title_mob_id: 0..0xFFFF,
          user_title: binary(),
          gem_sockets: [{gem_id :: 0..0xFFFF, rest_count :: 0..255}],
          max_socket_count: 0..255,
          created_socket_count: 0..255,
          end_time: Proto.Packets.ItemAttr.end_time(),
          random_option_changed_count: 0..255,
          option_flag: 0..1,
          options: [Proto.Packets.ItemAttr.option()]
        }
end

defmodule Proto.Packets.ItemAttr.Armor do
  @moduledoc "The attribute of an armor, a shield, boots and a bracelet (the bracelet in another wire order)."
  @enforce_keys [
    :class,
    :upgrade,
    :strengthen,
    :upgrade_fail_count,
    :bound,
    :end_time,
    :random_option_changed_count,
    :option_flag,
    :options
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :armor | :shield | :boot | :bracelet,
          upgrade: 0..255,
          strengthen: 0..255,
          upgrade_fail_count: 0..255,
          bound: boolean(),
          end_time: Proto.Packets.ItemAttr.end_time(),
          random_option_changed_count: 0..255,
          option_flag: 0..1,
          options: [Proto.Packets.ItemAttr.option()]
        }
end

defmodule Proto.Packets.ItemAttr.Furniture do
  @moduledoc "The attribute of a furniture item. `loc_x`, `loc_y`, `loc_z` and `direct` are the raw bits of a float."
  @enforce_keys [
    :class,
    :flag,
    :furniture_id,
    :end_time,
    :loc_x,
    :loc_y,
    :loc_z,
    :direct,
    :endure_end_time,
    :endure_grade,
    :reward_money
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :furniture,
          flag: 0..255,
          furniture_id: 0..0xFFFF,
          end_time: Proto.Packets.ItemAttr.end_time(),
          loc_x: non_neg_integer(),
          loc_y: non_neg_integer(),
          loc_z: non_neg_integer(),
          direct: non_neg_integer(),
          endure_end_time: non_neg_integer(),
          endure_grade: 0..255,
          reward_money: non_neg_integer()
        }
end

defmodule Proto.Packets.ItemAttr.Decoration do
  @moduledoc "The attribute of a decoration."
  @enforce_keys [:class, :end_time, :bound]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :decoration, end_time: Proto.Packets.ItemAttr.end_time(), bound: boolean()}
end

defmodule Proto.Packets.ItemAttr.BindItem do
  @moduledoc "The attribute of a bind item: up to 10 stored portals `{map_id, x, y}`."
  @enforce_keys [:class, :portals]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :binditem,
          portals: [{map_id :: 0..0xFFFF, x :: non_neg_integer(), y :: non_neg_integer()}]
        }
end

defmodule Proto.Packets.ItemAttr.ItemChest do
  @moduledoc "The attribute of an item chest: a flag (0..15) and up to 8 contents."
  @enforce_keys [:class, :flag, :contents]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :itemchest, flag: 0..15, contents: [non_neg_integer()]}
end

defmodule Proto.Packets.ItemAttr.Riding do
  @moduledoc "The attribute of a mount."
  @enforce_keys [:class, :hungry_point, :end_time, :ride_num, :during_riding, :bound, :hp, :grade, :rare_fail_count]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :riding,
          hungry_point: 0..0xFFFF,
          end_time: Proto.Packets.ItemAttr.end_time(),
          ride_num: 0..0x7FFF,
          during_riding: boolean(),
          bound: boolean(),
          hp: non_neg_integer(),
          grade: 0..255,
          rare_fail_count: 0..0xFFFF
        }
end

defmodule Proto.Packets.ItemAttr.Capsule do
  @moduledoc "The attribute of a capsule. `usable_time` is raw."
  @enforce_keys [:class, :content, :usable_time]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :capsule, content: non_neg_integer(), usable_time: non_neg_integer()}
end

defmodule Proto.Packets.ItemAttr.ClosedCard do
  @moduledoc "The attribute of a closed card."
  @enforce_keys [:class, :serial_number, :card_id, :star, :group]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :closedcard,
          serial_number: non_neg_integer(),
          card_id: 0..0xFFFF,
          star: 0..255,
          group: 0..0xFFFF
        }
end

defmodule Proto.Packets.ItemAttr.OpenCard do
  @moduledoc "The attribute of an open card."
  @enforce_keys [:class, :serial_number, :star]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :opencard, serial_number: non_neg_integer(), star: 0..255}
end

defmodule Proto.Packets.ItemAttr.Pet do
  @moduledoc "The attribute of a pet (class `pup`)."
  @enforce_keys [:class, :pet_reg_num, :pet_id, :name, :summoning]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          class: :pup,
          pet_reg_num: non_neg_integer(),
          pet_id: non_neg_integer(),
          name: binary(),
          summoning: 0..255
        }
end

defmodule Proto.Packets.ItemAttr.None do
  @moduledoc """
  The attribute of a class without fields: one byte for `skillscroll`, `wtlicence` and `gbcoin` (written as 0,
  ignored on decode; the original never writes it, D07-B14), none for `kq` and `money`.
  """
  @enforce_keys [:class]
  defstruct @enforce_keys
  @type t :: %__MODULE__{class: :skillscroll | :wtlicence | :gbcoin | :kq | :money}
end
