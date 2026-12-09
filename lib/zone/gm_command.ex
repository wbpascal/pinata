defmodule Zone.GmCommand do
  @moduledoc """
  The GM command frame (`docs/technical/flows/gm-commands.md`): a `0x2001` chat line that starts with `&` is a
  command. `parse/1` splits the line, `lookup/2` finds its handler in the one command table and checks the admin
  level, `number/1` reads a numeric argument.

  `Zone.GmCommand` is the GM command flow module of the Zone connection (`Zone.Flow`, rule:
  `docs/technical/flow-modules.md`); it changes only the field `items` of the connection state (the item and money
  commands below). `Zone.Handler` hands it every
  `0x2001` line that starts with `&` in the world, before every chat rule: such a line is never shown as chat.
  `packet/2`: a character with admin level 0 gets no answer and no log line. Otherwise the line is cut at 100 bytes,
  logged (`info`, `GM command: character …: …`, Z11-B1 fixed) and parsed; an unknown word answers `0x2011`
  "Invalid command : <word>", a known word with too low a level nothing. `&adminlevel` answers "Admin level is <n>".
  `perform/1` runs `&hide`, `&show` and `&dimension <n>` on the map instance (`Zone.Presence.action/2`,
  `Zone.MapInstance.action/3`) and `&kickout <name>`, which finds the session of the name on any node and kicks it
  (`Cluster.Sessions.kick/2`), answering "<name> is banned" (P02-B41 fixed) or "<name> is not in game" (Z11-B6
  fixed); it does not wait for the kick. `&linkto` is handed to the map change flow: `packet/2` returns the effect of
  `Zone.Link.linkto/3`. A map instance found dead is `{:error, :map_lost}`, one that does not answer in 5 s
  `{:error, :map_timeout}`; the handler answers both.

  Item and money commands (the first item flows, `docs/technical/flow-modules.md`, "Item flows"): `Zone.GmCommand`
  owns the field `items` (`Zone.Items`) of the connection state for them. `&makeitem <InxName> [-l<lot>]` (level 100)
  creates one instance (`Zone.Items.fresh_gm/2`; the lot is `MaxLot` unless `-l` names one; `-u -s -p -e -n` are ignored)
  in the first free of the 48 inventory cells and answers `0x3001`; `&getmoney <n>` (level 100) adds 1 to
  4,294,967,295 cen, at most up to `Zone.Items.max_cen/0`, and answers `0x1033` only; `&cleariv` (level 1) destroys
  every shown inventory instance (box 9) and answers one `0x3001` with an empty cell per instance, in slot order.
  Each runs one `Persistence` operation with its game log rows (`gm_item_created`, `gm_cen_added`,
  `gm_item_destroyed`) in one transaction, and `result/2` replaces the item state only after it succeeded. A refused
  command answers nothing and writes one `debug` line; a mismatch or a database failure closes the connection with an
  `error` line. `&sethp <n>` and `&setsp <n>` (level 100) set HP / SP between 1 and the maximum on the map instance
  (`Zone.MapInstance.action/3`) and answer `0x240E` / `0x240F`: Z11 §4.4 infers no packet, but the capture (scenario
  21, capture-validation §20.3) shows both, and a capture wins. No game log row.

  Rule: GM commands have no Korean alias words, now or later. Only the English word of the original's command table
  is built. The original's table also holds a Korean word (CP949) for some commands; such a word is an unknown word
  here and answers "Invalid command : <word>" like any other. A command built later gets its English word only
  (decision: issue 28, point 2).

  Source: `docs/pseudocode/zone/Z11-gm-commands.md` §1 (`so_ply_AdminCommand` @ FUN_00427a40, the argument split
  `ListIter_AmpCmdArgument` @ FUN_00427550). Fixed original-server bugs: every command line of a character with an
  admin level above 0 is logged, whatever the level (Z11-B1: the original logs none above 100); an argument
  longer than 32 bytes is cut, not copied past its buffer (Z11-B2). The item commands: Z11 §4.3 (`&makeitem`,
  `&cleariv`), §4.4 (`&sethp`, `&setsp`), §7.4 (`&getmoney`). An unknown name or a full inventory answers nothing,
  as the original (Z11-B12 kept); `&getmoney` with an amount below 1 adds nothing (Z11-B31 fixed: the original adds
  the unsigned value) and sends no `0x300A` (Z11-B32 fixed: the original repeats the last pick-up message); Z11-B8
  cannot occur (no key list). An empty line is never a command (Z11-B43: the handler matches `"&" <> _`).
  """

  @behaviour Zone.Flow

  alias Proto.Packets.ActChatReq
  alias Proto.Packets.ActNoticeCmd
  alias Proto.Packets.CharCenchangeCmd

  @type handler ::
          :hide
          | :show
          | :dimension
          | :linkto
          | :kickout
          | :adminlevel
          | :makeitem
          | :getmoney
          | :cleariv
          | :sethp
          | :setsp
  @type request ::
          {:action, Zone.Presence.t(),
           :hide | :show | {:dimension, integer()} | {:set_hp, integer()} | {:set_sp, integer()}}
          | {:kickout, Cluster.Registry.world_id(), name :: binary()}
          | {:make_item, Persistence.item_owner(), Persistence.new_item()}
          | {:add_cen, Persistence.item_owner(), expected :: non_neg_integer(), amount :: pos_integer()}
          | {:clear_inventory, Persistence.item_owner(), [Zone.Items.Instance.t()]}
  @type failure :: {:error, :mismatch | :database}
  @type result ::
          {:error, Zone.Presence.unanswered()}
          | {:packets, [struct()]}
          | {:notice, String.t()}
          | {:made, {:ok, Persistence.item_instance()} | failure()}
          | {:cen, {:ok, non_neg_integer()} | failure()}
          | {:cleared, [Zone.Items.Instance.t()], :ok | failure()}

  @line_bytes 100
  @word_bytes 20
  @arg_bytes 32
  @max_args 12

  # The command table: word (bytes after `&`, case-sensitive), the lowest admin level, the handler. Only the English
  # word of the original's table: no Korean alias words (module doc).
  # `AdminLvSet.shn` is not loaded: it changes only the levels of `&scrint`, `&templink` and `&oxblock`; load it when
  # the first of those is built (issue 93).
  @commands [
    {"&hide", 10, :hide},
    {"&show", 10, :show},
    {"&linkto", 10, :linkto},
    {"&kickout", 10, :kickout},
    {"&adminlevel", 1, :adminlevel},
    {"&dimension", 100, :dimension},
    {"&makeitem", 100, :makeitem},
    {"&getmoney", 100, :getmoney},
    {"&cleariv", 1, :cleariv},
    {"&sethp", 100, :sethp},
    {"&setsp", 100, :setsp}
  ]

  @inventory 9
  @max_getmoney 4_294_967_295

  @doc "The check of a GM command line (`0x2001` starting with `&`) of a player in the world."
  @impl Zone.Flow
  @spec packet(Zone.Handler.t(), struct()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def packet(%Zone.Handler{presence: %Zone.Presence{admin_level: 0}} = state, %ActChatReq{}), do: {state, []}

  # so_ply_AdminCommand (Z11 §1): the line is cut at 100 bytes and logged before the lookup (Z11-B1 fixed)
  def packet(%Zone.Handler{presence: %Zone.Presence{} = p} = state, %ActChatReq{content: content}) do
    line = binary_part(content, 0, min(byte_size(content), @line_bytes))
    {word, args} = parse(line)
    log = {:log, :info, "GM command: character #{inspect(p.name)}: #{inspect(line)}"}
    {state, [log | command(lookup(word, p.admin_level), word, args, state, p)]}
  end

  defp command(:unknown, word, _args, _state, _p),
    do: [{:send, %ActNoticeCmd{unused: 0, text: "Invalid command : " <> word}}]

  defp command(:denied, _word, _args, _state, _p), do: []

  defp command({:ok, :adminlevel}, _word, _args, _state, p),
    do: [{:send, %ActNoticeCmd{unused: 0, text: "Admin level is #{p.admin_level}"}}]

  defp command({:ok, :hide}, _word, _args, _state, p), do: [ask({:action, p, :hide})]
  defp command({:ok, :show}, _word, _args, _state, p), do: [ask({:action, p, :show})]

  defp command({:ok, :dimension}, _word, args, _state, p),
    do: [ask({:action, p, {:dimension, number(first(args))}})]

  defp command({:ok, :kickout}, _word, args, _state, p), do: [ask({:kickout, p.world_no, first(args)})]
  defp command({:ok, :linkto}, _word, args, state, p), do: [Zone.Link.linkto(args, p, state.session)]

  defp command({:ok, :sethp}, _word, args, _state, p), do: [ask({:action, p, {:set_hp, number(first(args))}})]
  defp command({:ok, :setsp}, _word, args, _state, p), do: [ask({:action, p, {:set_sp, number(first(args))}})]

  # ac_Makeitem (Z11 §4.3): only -l; an unknown name or a full inventory answers nothing (Z11-B12 kept)
  defp command({:ok, :makeitem}, _word, [], _state, _p), do: [debug("&makeitem ignored: no item name")]

  defp command({:ok, :makeitem}, _word, [name | options], %Zone.Handler{items: %Zone.Items{} = items}, _p) do
    lot = lot_option(options)

    with {:name, {:ok, id}} <- {:name, Zone.Items.id_of(name)},
         {:ok, fresh} <- Zone.Items.fresh_gm(id, lot),
         {:slot, {:ok, slot}} <- {:slot, Zone.Items.free_slot(items)} do
      [ask({:make_item, items.owner, Map.put(fresh, :slot, slot)})]
    else
      {:name, :error} ->
        [debug("&makeitem ignored: no item named #{inspect(name)}")]

      {:error, :unknown_item} ->
        [debug("&makeitem ignored: no item named #{inspect(name)}")]

      {:error, {:lot, max}} ->
        [debug("&makeitem ignored: lot #{lot} of #{name} out of range 1..#{max}")]

      {:error, {:class_not_built, class}} ->
        [debug("&makeitem ignored: #{name}: items of class #{class} are not built yet")]

      {:slot, :error} ->
        [debug("&makeitem ignored: inventory full")]
    end
  end

  # ac_Getmoney (Z11 §7.4): 1 .. 2^32 - 1 (Z11-B31 fixed), clamped to the room left in the purse
  defp command({:ok, :getmoney}, _word, args, %Zone.Handler{items: %Zone.Items{} = items}, _p) do
    n = integer(first(args))
    room = Zone.Items.max_cen() - items.cen

    cond do
      n < 1 or n > @max_getmoney -> [debug("&getmoney ignored: amount out of range")]
      room <= 0 -> [debug("&getmoney ignored: the purse is full")]
      true -> [ask({:add_cen, items.owner, items.cen, min(n, room)})]
    end
  end

  # ac_Cleariv (Z11 §4.3): every shown inventory instance; :unknown and :invalid occupants stay
  defp command({:ok, :cleariv}, _word, _args, %Zone.Handler{items: %Zone.Items{} = items}, _p) do
    hidden = Enum.count(items.cells, fn {{box, _slot}, o} -> box == @inventory and o in [:unknown, :invalid] end)
    line = if hidden > 0, do: [debug("&cleariv: #{hidden} item instances not shown to the client stay")], else: []

    case Zone.Items.instances(items, @inventory) do
      [] -> line
      instances -> line ++ [ask({:clear_inventory, items.owner, instances})]
    end
  end

  # the options after the name while they start with "-": the last -l / -L wins, every other option is ignored
  defp lot_option(options) do
    options
    |> Enum.take_while(&String.starts_with?(&1, "-"))
    |> Enum.reduce(:full, fn
      <<?-, l, rest::binary>>, _lot when l in [?l, ?L] -> number(rest)
      _other, lot -> lot
    end)
  end

  defp debug(text), do: {:log, :debug, text}

  defp ask(request), do: {:perform, {:gm, request}}

  defp first([arg | _]), do: arg
  defp first([]), do: ""

  @doc "Runs a GM command request in the connection process."
  @impl Zone.Flow
  @spec perform(request()) :: result()
  def perform({:action, %Zone.Presence{} = p, action}) do
    case Zone.Presence.action(p, action) do
      {:ok, packets} -> {:packets, packets}
      {:error, :map_lost} = lost -> lost
      {:error, :map_timeout} = timeout -> timeout
    end
  end

  def perform({:make_item, owner, new}), do: {:made, Persistence.gm_create_item(owner, new)}
  def perform({:add_cen, owner, expected, amount}), do: {:cen, Persistence.gm_add_cen(owner, expected, amount)}

  def perform({:clear_inventory, owner, instances}) do
    stored = Enum.map(instances, &Map.take(&1, [:key, :slot, :item_id, :lot]))
    {:cleared, instances, Persistence.gm_clear_inventory(owner, stored)}
  end

  def perform({:kickout, world_no, name}) do
    case Cluster.Sessions.find_character(world_no, name) do
      {:ok, pid} ->
        :ok = Cluster.Sessions.kick(pid, 0x068B)
        {:notice, name <> " is banned"}

      :error ->
        {:notice, name <> " is not in game"}
    end
  end

  @doc """
  The answer to the result of a GM command request (never `{:error, :map_lost}` or `{:error, :map_timeout}`: the
  handler answers them).
  """
  @impl Zone.Flow
  @spec result(Zone.Handler.t(), result()) :: {Zone.Handler.t(), Zone.Flow.effects()}
  def result(state, {:packets, packets}), do: {state, for(p <- packets, do: {:send, p})}
  def result(state, {:notice, text}), do: {state, [{:send, %ActNoticeCmd{unused: 0, text: text}}]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:made, {:ok, row}}) do
    case Zone.Items.put_stored(items, row) do
      {:ok, items, instance} ->
        cell = {@inventory, instance.slot}
        {%{state | items: items}, [{:send, Zone.Items.cell_change(cell, cell, instance)}]}

      {:error, reason} when reason in [:unknown, :invalid] ->
        {state, [failed(state, "&makeitem", "created item unreadable")]}
    end
  end

  def result(state, {:made, {:error, reason}}), do: {state, [failed(state, "&makeitem", failure_text(reason))]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:cen, {:ok, cen}}),
    do: {%{state | items: Zone.Items.put_cen(items, cen)}, [{:send, %CharCenchangeCmd{cen: cen}}]}

  def result(state, {:cen, {:error, reason}}), do: {state, [failed(state, "&getmoney", failure_text(reason))]}

  def result(%Zone.Handler{items: %Zone.Items{} = items} = state, {:cleared, instances, :ok}) do
    instances = Enum.sort_by(instances, & &1.slot)
    items = Enum.reduce(instances, items, &Zone.Items.delete(&2, @inventory, &1.slot))
    sends = for i <- instances, do: {:send, Zone.Items.cell_change({@inventory, i.slot}, {@inventory, i.slot}, :empty)}
    {%{state | items: items}, sends}
  end

  def result(state, {:cleared, _instances, {:error, reason}}),
    do: {state, [failed(state, "&cleariv", failure_text(reason))]}

  defp failure_text(:mismatch), do: "item state differs from the database"
  defp failure_text(:database), do: "database failure"

  defp failed(%Zone.Handler{items: %Zone.Items{owner: owner}}, command, text),
    do: {:close, :error, "item operation failed: #{command}, character #{owner.character_id}: #{text}"}

  @doc """
  Splits a command line into its word and arguments. Only the first 100 bytes count. Tokens are separated by spaces;
  `"` opens or closes a quoted run (spaces inside belong to the token) and is dropped; `\\` takes the next byte
  literally. Empty tokens are dropped. The word is cut at 20 bytes, at most 12 arguments are kept, each cut at 32 bytes.
  """
  @spec parse(binary()) :: {word :: binary(), args :: [binary()]}
  def parse(line) do
    line = binary_part(line, 0, min(byte_size(line), @line_bytes))

    case tokens(line, false, <<>>, []) do
      [word | args] -> {cut(word, @word_bytes), args |> Enum.take(@max_args) |> Enum.map(&cut(&1, @arg_bytes))}
      [] -> {<<>>, []}
    end
  end

  defp tokens(<<>>, _quoted, token, acc), do: Enum.reverse(push(token, acc))
  defp tokens(<<?\\, b, rest::binary>>, q, token, acc), do: tokens(rest, q, <<token::binary, b>>, acc)
  defp tokens(<<?\\>>, q, token, acc), do: tokens(<<>>, q, token, acc)
  defp tokens(<<?", rest::binary>>, q, token, acc), do: tokens(rest, not q, token, acc)
  defp tokens(<<?\s, rest::binary>>, false, token, acc), do: tokens(rest, false, <<>>, push(token, acc))
  defp tokens(<<b, rest::binary>>, q, token, acc), do: tokens(rest, q, <<token::binary, b>>, acc)

  defp push(<<>>, acc), do: acc
  defp push(token, acc), do: [token | acc]

  defp cut(bin, n), do: binary_part(bin, 0, min(byte_size(bin), n))

  @doc "The handler of a command word for an admin level: `:denied` for a known word that needs a higher level."
  @spec lookup(binary(), non_neg_integer()) :: {:ok, handler()} | :denied | :unknown
  def lookup(word, level) do
    case List.keyfind(@commands, word, 0) do
      {_word, needed, handler} when level >= needed -> {:ok, handler}
      {_word, _needed, _handler} -> :denied
      nil -> :unknown
    end
  end

  @doc """
  A number argument as the original's `sscanf("%d")` reads it: leading spaces skipped, an optional sign, digits;
  the digits up to the first other byte count (`"12x"` is 12), no digits is 0. Clamped to the signed 32-bit range.
  """
  @spec number(binary()) :: integer()
  def number(text), do: text |> integer() |> max(-2_147_483_648) |> min(2_147_483_647)

  # number/1 without the clamp (&getmoney reads amounts up to 2^32 - 1)
  defp integer(text) do
    text = String.trim_leading(text, " ")

    {sign, digits} =
      case text do
        <<?-, rest::binary>> -> {-1, rest}
        <<?+, rest::binary>> -> {1, rest}
        _ -> {1, text}
      end

    case digits do
      <<d, _::binary>> when d in ?0..?9 ->
        {n, _rest} = Integer.parse(digits)
        sign * n

      _ ->
        0
    end
  end
end
