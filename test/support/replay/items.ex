defmodule Replay.Items do
  @moduledoc """
  Item records of the replay harness: the wire size of an item's attribute, the records of `0x1047` and `0x3C08`,
  the seeds that `Factory.item_instance/1` stores, the tail of `0x305C` behind the attribute, the stale bytes of a
  weapon's `usertitle` as mask ranges, the page order of `0x3C08` and the comparison of the database with a list
  written in the test (`docs/technical/testing.md`, "Database state after a transcript").

  The size table follows the reconstruction (`docs/pseudocode/db/D07-character-reward-items.md` §1.3) and is checked
  against every item record of the transcripts (`test/replay/items_test.exs`); it is an oracle independent of
  server code. `test/proto/item_attr_test.exs` checks that the attribute structs (`Proto.Packets.ItemAttr`) agree
  with it.
  """

  import Bitwise

  @type owner :: {:character, pos_integer()} | {:account, pos_integer()}
  @type item_record :: %{box: non_neg_integer(), slot: non_neg_integer(), item_id: 0..0xFFFF, attr: binary()}
  @type seed :: %{
          owner: owner(),
          box: non_neg_integer(),
          slot: non_neg_integer(),
          item_id: 0..0xFFFF,
          lot: pos_integer(),
          attr: binary() | nil
        }
  @type cell ::
          {box :: non_neg_integer(), slot :: non_neg_integer(), item_id :: non_neg_integer(), lot :: pos_integer()}

  @doc """
  The wire size of the attribute of an item. `attr` is the binary that starts at the attribute (it may be longer);
  a byte beyond its end reads as 0. An item without an `ItemInfo` row has no attribute.
  """
  @spec attr_size(0..0xFFFF, binary()) :: non_neg_integer()
  def attr_size(item_id, attr) do
    case class_no(item_id) do
      {:ok, class} -> class_size(class, attr)
      :error -> 0
    end
  end

  # The number of the item's class (`ItemClassEnum`): the tables below use the numbers of the reconstruction, the
  # game data loads the class as an atom.
  defp class_no(item_id) do
    with {:ok, %{class: class}} <- GameData.fetch(GameData.ItemInfo, item_id) do
      {"Class", {:enum, classes}} = GameData.ItemInfo.__schema__().columns[:class]
      classes |> Enum.filter(&match?({_no, ^class}, &1)) |> class_found()
    end
  end

  defp class_found([{no, _class}]), do: {:ok, no}
  defp class_found([]), do: :error

  defp class_size(class, _attr) when class in [0, 11, 12, 14, 16, 19, 20, 22, 25, 28, 33, 34], do: 1
  defp class_size(class, _attr) when class in [1, 3, 21, 35], do: 2
  defp class_size(class, _attr) when class in [2, 18, 24, 26, 27, 37], do: 4
  defp class_size(4, attr), do: 0x26 + 3 * (byte_at(attr, 0x25) >>> 1)
  defp class_size(5, attr), do: 0x41 + 3 * (byte_at(attr, 0x40) >>> 1)
  defp class_size(class, attr) when class in [6, 7, 8, 38], do: 0x0D + 3 * (byte_at(attr, 0x0C) >>> 1)
  defp class_size(9, _attr), do: 0x24
  defp class_size(10, _attr), do: 8
  defp class_size(13, attr), do: 1 + 10 * byte_at(attr, 0)
  defp class_size(15, attr), do: 1 + 8 * (byte_at(attr, 0) &&& 0x0F)
  defp class_size(17, _attr), do: 0
  defp class_size(23, _attr), do: 0x13
  defp class_size(29, _attr), do: 0x0C
  defp class_size(30, _attr), do: 9
  defp class_size(31, _attr), do: 5
  defp class_size(36, _attr), do: 0x1A
  defp class_size(_class, _attr), do: 0

  defp byte_at(bin, at) when byte_size(bin) > at, do: :binary.at(bin, at)
  defp byte_at(_bin, _at), do: 0

  @doc """
  The attribute without the stale bytes the original leaves behind the NUL of a weapon's `usertitle` (offsets 0x1B
  to 0x2F): those bytes are zeroed from the first NUL on. Every other attribute is returned unchanged.
  """
  @spec without_stale(0..0xFFFF, binary()) :: binary()
  def without_stale(item_id, attr) do
    case {class_no(item_id), attr} do
      {{:ok, 5}, <<head::binary-size(0x1B), title::binary-size(21), rest::binary>>} ->
        [text | _] = :binary.split(title, <<0>>)
        <<head::binary, text::binary, 0::size((21 - byte_size(text)) * 8), rest::binary>>

      _other ->
        attr
    end
  end

  @doc """
  The stale bytes of `<<item_id::little-16, attr::binary>>` as `{offset, size}` ranges from the item ID on: for a
  weapon (class 5) the bytes of `usertitle` (attribute offsets 0x1B to 0x2F) from its first NUL on, else none.
  """
  @spec title_stale(binary()) :: [{non_neg_integer(), non_neg_integer()}]
  def title_stale(<<item_id::little-16, attr::binary>>) do
    case {class_no(item_id), attr} do
      {{:ok, 5}, <<_head::binary-size(0x1B), title::binary-size(21), _rest::binary>>} ->
        [text | _] = :binary.split(title, <<0>>)
        [{2 + 0x1B + byte_size(text), 21 - byte_size(text)}]

      _other ->
        []
    end
  end

  def title_stale(_item), do: []

  @doc "`title_stale/1` for a `0x3001` payload (the item starts behind the two locations)."
  @spec cell_title(binary()) :: [{non_neg_integer(), non_neg_integer()}]
  def cell_title(<<_cells::binary-size(4), item::binary>>),
    do: for({off, size} <- title_stale(item), do: {off + 4, size})

  def cell_title(_payload), do: []

  @doc "`title_stale/1` for a `0x305C` payload (the item starts behind the buy-back handle)."
  @spec sell_title(binary()) :: [{non_neg_integer(), non_neg_integer()}]
  def sell_title(<<_handle::16, item::binary>>), do: for({off, size} <- title_stale(item), do: {off + 2, size})
  def sell_title(_payload), do: []

  @doc """
  Reads `count` item records `<<datasize, location::little-16, item_id::little-16, attr::binary-size(datasize - 4)>>`
  (box = location >>> 10, slot = location &&& 0x3FF): the entries of `0x1047` after its 3 header bytes and of
  `0x3C08` after its 12. Returns the records and the rest.
  """
  @spec records(binary(), non_neg_integer()) :: {[item_record()], binary()}
  def records(binary, count), do: records(binary, count, [])

  defp records(rest, 0, acc), do: {Enum.reverse(acc), rest}

  defp records(<<size, location::little-16, item_id::little-16, rest::binary>>, count, acc) when size >= 4 do
    attr_size = size - 4
    <<attr::binary-size(^attr_size), rest::binary>> = rest
    record = %{box: location >>> 10, slot: location &&& 0x3FF, item_id: item_id, attr: attr}
    records(rest, count - 1, [record | acc])
  end

  @doc "The offset in a `0x305C` payload where the stale bytes behind the item's attribute start."
  @spec sell_tail(binary()) :: non_neg_integer()
  def sell_tail(<<_handle::16, item_id::little-16, attr::binary>>), do: 4 + attr_size(item_id, attr)
  def sell_tail(payload), do: byte_size(payload)

  @doc """
  The transcript with the payloads of every run of consecutive server `0x3C08` lines of one connection sorted by
  their page: the original sends the four pages of a storage opening in the order of its database answers, the
  rebuild in page order 0 to 3 (`docs/technical/flows/storage.md`). Indices, times and every other line stay.
  """
  @spec storage_pages_in_order(Replay.Transcript.t()) :: Replay.Transcript.t()
  def storage_pages_in_order(%Replay.Transcript{} = transcript) do
    packets =
      transcript.packets
      |> Enum.chunk_by(&if(&1.dir == :server and &1.opcode == 0x3C08, do: {:pages, &1.conn}, else: {:other, &1.index}))
      |> Enum.flat_map(fn run ->
        payloads = run |> Enum.map(& &1.payload) |> Enum.sort_by(&storage_page/1)
        for {packet, payload} <- Enum.zip(run, payloads), do: %{packet | payload: payload}
      end)

    %{transcript | packets: packets}
  end

  defp storage_page(<<_cen::64, _pages, page, _rest::binary>>), do: page
  defp storage_page(_payload), do: 0

  @doc """
  The seeds of every server `0x1047` of the connection `conn` (a Zone connection is one map entry, so its name
  selects one login burst), in transcript order, each with `owner`, the lot read from the attribute and the
  attribute bytes of the record.
  """
  @spec from_burst(Replay.Transcript.t(), String.t(), owner()) :: [seed()]
  def from_burst(%Replay.Transcript{} = transcript, conn, owner) do
    for %{dir: :server, opcode: 0x1047, conn: ^conn, payload: <<count, _box, _flag, rest::binary>>} <-
          transcript.packets,
        record <- elem(records(rest, count), 0) do
      %{
        owner: owner,
        box: record.box,
        slot: record.slot,
        item_id: record.item_id,
        lot: lot(record.item_id, record.attr),
        attr: record.attr
      }
    end
  end

  @doc """
  Seeds from database rows `{owner, box, slot, item_id, lot}`: each takes the attribute of the burst seed of the
  same owner, box and slot, or `nil` (the item's default attributes) when the burst has none. Raises
  `ArgumentError` when the burst seed of that cell has another item ID.
  """
  @spec with_attrs([{owner(), non_neg_integer(), non_neg_integer(), 0..0xFFFF, pos_integer()}], [seed()]) :: [seed()]
  def with_attrs(rows, burst) do
    for {owner, box, slot, item_id, lot} <- rows do
      attr =
        case Enum.find(burst, &(&1.owner == owner and &1.box == box and &1.slot == slot)) do
          nil ->
            nil

          %{item_id: ^item_id, attr: attr} ->
            attr

          %{item_id: other} ->
            raise ArgumentError,
                  "#{inspect(owner)} box #{box} slot #{slot}: the row has item #{item_id}, the burst #{other}"
        end

      %{owner: owner, box: box, slot: slot, item_id: item_id, lot: lot, attr: attr}
    end
  end

  # The lot of an item by its class: ByteLot u8, classes 1 and 3 u16, class 2 u32; every other item is one.
  defp lot(item_id, attr) do
    case {class_no(item_id), attr} do
      {{:ok, 0}, <<lot, _::binary>>} -> max(lot, 1)
      {{:ok, c}, <<lot::little-16, _::binary>>} when c in [1, 3] -> max(lot, 1)
      {{:ok, 2}, <<lot::little-32, _::binary>>} -> max(lot, 1)
      _other -> 1
    end
  end

  @doc """
  Compares the database with `expected`: `[cen: [{character_id, amount}], storage_cen: [{account_id, amount}],
  items: [{owner, [{box, slot, item_id, lot}]}]]` (every key optional; `storage_cen` is the cen of the account
  storage, 0 without a row). Waits until no session is left first (a Zone connection saves while it ends).
  The items of a listed owner are compared as a complete set, so a row too many fails too; a non-stackable item has
  lot 1. Fails the test with one line per difference.
  """
  @spec assert_database(keyword()) :: :ok
  def assert_database(expected) do
    expected = Keyword.validate!(expected, cen: [], storage_cen: [], items: [])
    :ok = TestSessions.wait_none()

    cen =
      for {id, amount} <- expected[:cen],
          (got = Factory.cen(id)) != amount,
          do: "cen of character #{id}: expected #{amount}, got #{got}"

    storage =
      for {id, amount} <- expected[:storage_cen],
          (got = Factory.storage_cen(id)) != amount,
          do: "storage cen of account #{id}: expected #{amount}, got #{got}"

    items =
      Enum.flat_map(expected[:items], fn {owner, cells} ->
        want = Enum.sort(cells)
        got = Factory.item_instances(owner)

        for(cell <- want -- got, do: "#{inspect(owner)} missing: #{inspect(cell)}") ++
          for cell <- got -- want, do: "#{inspect(owner)} unexpected: #{inspect(cell)}"
      end)

    case cen ++ storage ++ items do
      [] -> :ok
      lines -> ExUnit.Assertions.flunk(Enum.join(["database differs:" | lines], "\n"))
    end
  end
end
