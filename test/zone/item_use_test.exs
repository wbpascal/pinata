defmodule Zone.ItemUseTest do
  # The item use flow (Zone.ItemUse) called directly: the test process is the connection, a map instance RouN of
  # world 200, TestFlow runs the effects. No sockets (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.BatHpchangeCmd
  alias Proto.Packets.BatSpchangeCmd
  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.ItemUseabortCmd
  alias Proto.Packets.ItemUseAck
  alias Proto.Packets.ItemUsecompleteCmd
  alias Proto.Packets.ItemUseReq

  @moduletag capture_log: true

  # BestLowHpPotion (HP up 250), BestLowSpPotion (SP up 230), BlackPotion (HP up 473, SP up 477), the skill scroll
  # TripleHit01 (DemandLv 3, UseClass 2), BestLowConHPPotion (abstate), Q_KingChoco (Type 3), LowHpPotion
  # (DemandLv 15), SenHighHpPotion (DemandLv 60, UseClass 33), the worn ShortSword
  @potion 3500
  @sp_potion 3505
  @black 4400
  @scroll 4700
  @con_potion 3510
  @choco 3428
  @low_potion 3501
  @sen_potion 62_930
  @sword 250

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("itemuse", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  # A character with the items (`{box, slot, item_id, lot}`), entered and in the world; its presence and the state
  # of its connection.
  defp in_world!(%{uid: uid}, items, attrs \\ %{}) do
    attrs = Map.merge(%{world_id: 200, name: "Use1", hp: 633, sp: 738, level: 33, class: 1}, attrs)
    c = Factory.character(uid, attrs)

    for {box, slot, item_id, lot} <- items do
      :stored =
        Factory.item_instance(%{owner: {:character, c.id}, box: box, slot: slot, item_id: item_id, lot: lot, attr: nil})
    end

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: attrs.name,
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = items} =
             Zone.Presence.enter(entry, "127.0.0.1", self())

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, items: items, session: self()}}
  end

  defp set_hp(map, %Zone.Presence{handle: h}, hp, sp \\ nil) do
    :sys.replace_state(map, fn s ->
      update_in(s.players[h].character, fn c -> %{c | hp: hp, sp: sp || c.sp} end)
    end)
  end

  defp live(map, %Zone.Presence{handle: h}), do: Map.fetch!(:sys.get_state(map).players, h)

  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp use_item(state, slot, box \\ 9), do: run(fn -> Zone.ItemUse.packet(state, %ItemUseReq{slot: slot, box: box}) end)

  defp stored(p), do: Factory.item_instances({:character, p.character_id})

  defp used_rows,
    do: Persistence.Repo.active().all(from(g in Persistence.GameLog, where: g.type == "item_used", select: g.details))

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  # -- tests

  test "a potion at full HP answers 0x713; nothing is written", t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    {%{sent: [ack], state: after_state, closed?: false}, log} = use_item(state, 0)
    assert ack == %ItemUseAck{error: 0x713, item: @potion, box: 9}
    assert after_state == state
    assert stored(p) == [{9, 0, @potion, 13}]
    assert used_rows() == []
    refute log =~ "item use"
  end

  test "a potion below max HP: one piece, 0x301A, 0x3016, 0x3001, 0x240E; the cooldown is set", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 632)
    {%{sent: sent, state: used}, _log} = use_item(state, 0)

    assert [%ItemUsecompleteCmd{}, ack, %ItemCellchangeCmd{} = cell, %BatHpchangeCmd{hp: 633, order: 2}] = sent
    assert ack == %ItemUseAck{error: 0x700, item: @potion, box: 9}
    assert Proto.encode(cell) == <<0x01, 0x30>> <> Base.decode16!("00240024ac0d0c", case: :lower)
    assert {:ok, %{lot: 12}} = Zone.Items.fetch(used.items, 9, 0)
    assert stored(p) == [{9, 0, @potion, 12}]
    assert used_rows() == [%{"lot_after" => 12}]
    assert %{"UsePotion" => ready} = used.cooldowns
    assert ready > Clock.monotonic_time(:millisecond) + 2_000
    assert live(map, p).character.hp == 633
  end

  test "a second use inside the cooldown answers 0x70D; after it the potion is used again", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    {%{state: used}, _log} = use_item(state, 0)

    {%{sent: [ack], state: refused}, _log} = use_item(used, 0)
    assert ack == %ItemUseAck{error: 0x70D, item: @potion, box: 9}
    assert refused == used
    assert stored(p) == [{9, 0, @potion, 12}]

    # full HP inside the cooldown: 0x713 first
    set_hp(map, p, 633)
    {%{sent: [%ItemUseAck{error: 0x713}]}, _log} = use_item(used, 0)

    set_hp(map, p, 100)
    past = %{used | cooldowns: %{"UsePotion" => Clock.monotonic_time(:millisecond) - 1}}
    {%{sent: [%ItemUsecompleteCmd{} | _]}, _log} = use_item(past, 0)
    assert stored(p) == [{9, 0, @potion, 11}]
  end

  test "the last potion of a stack empties the cell in state and database", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 2, @potion, 1}])
    set_hp(map, p, 632)
    {%{sent: [_, _, cell, _], state: used}, _log} = use_item(state, 2)
    assert Proto.encode(cell) == <<0x01, 0x30>> <> Base.decode16!("02240224ffff", case: :lower)
    assert Zone.Items.fetch(used.items, 9, 2) == {:error, :empty}
    assert stored(p) == []
    assert used_rows() == [%{"lot_after" => 0}]
  end

  test "SP and both: only 0x240F; 0x240E then 0x240F; both with only SP low", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @sp_potion, 5}, {9, 1, @black, 5}])
    set_hp(map, p, 633, 700)
    {%{sent: [_, _, _, %BatSpchangeCmd{sp: 738}], state: state}, _log} = use_item(state, 0)

    state = %{state | cooldowns: %{}}
    set_hp(map, p, 100, 100)
    {%{sent: sent, state: state}, _log} = use_item(state, 1)
    assert [_, _, _, %BatHpchangeCmd{hp: 573, order: 2}, %BatSpchangeCmd{sp: 577}] = sent

    state = %{state | cooldowns: %{}}
    set_hp(map, p, 633, 100)
    {%{sent: [_, _, _, %BatSpchangeCmd{sp: 577}]}, _log} = use_item(state, 1)
    assert stored(p) == [{9, 0, @sp_potion, 4}, {9, 1, @black, 3}]
  end

  test "a consumable without a built effect answers 0x704 with a debug line; a quest item without", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @scroll, 1}, {9, 1, @con_potion, 5}, {9, 2, @choco, 5}])
    set_hp(map, p, 100)

    {%{sent: [ack]}, log} = use_item(state, 0)
    assert ack == %ItemUseAck{error: 0x704, item: @scroll, box: 9}

    assert log =~
             "[debug] Zone: item use refused: item 4700 (TripleHit01) has no use effect in this version, peer flow-test"

    {%{sent: [%ItemUseAck{error: 0x704, item: @con_potion}]}, log} = use_item(state, 1)
    assert log =~ "item use refused: item 3510 (BestLowConHPPotion) has no use effect"

    {%{sent: [%ItemUseAck{error: 0x704, item: @choco, box: 9}]}, log} = use_item(state, 2)
    refute log =~ "item use"
    assert stored(p) == [{9, 0, @scroll, 1}, {9, 1, @con_potion, 5}, {9, 2, @choco, 5}]
    assert used_rows() == []
  end

  test "level, class and lot refusals", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @low_potion, 5}, {9, 1, @potion, 60}], %{level: 1})
    set_hp(map, p, 100)
    {%{sent: [%ItemUseAck{error: 0x708, item: @low_potion, box: 9}]}, _log} = use_item(state, 0)
    {%{sent: [%ItemUseAck{error: 0x702, item: @potion, box: 9}]}, _log} = use_item(state, 1)
  end

  test "a level-60 fighter may not use SenHighHpPotion: 0x709", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @sen_potion, 5}], %{level: 60})
    set_hp(map, p, 100)
    {%{sent: [%ItemUseAck{error: 0x709, item: @sen_potion, box: 9}]}, _log} = use_item(state, 0)
  end

  test "box and slot refusals: box 8, an empty cell, slot 30 of box 8, box 6", t do
    {p, state} = in_world!(t, [{8, 12, @sword, 1}])
    {%{sent: [ack]}, _log} = use_item(state, 12, 8)
    assert ack == %ItemUseAck{error: 0x722, item: @sword, box: 8}
    {%{sent: [%ItemUseAck{error: 0x703, item: 0xFFFF, box: 8}]}, _log} = use_item(state, 11, 8)
    {%{sent: [%ItemUseAck{error: 0x702, item: 0xFFFF, box: 8}]}, _log} = use_item(state, 30, 8)
    {%{sent: [%ItemUseAck{error: 0x703, item: 0xFFFF, box: 9}]}, _log} = use_item(state, 0)
    {%{sent: [%ItemUseAck{error: 0x702, item: 0xFFFF, box: 6}]}, _log} = use_item(state, 0, 6)
    assert stored(p) == [{8, 12, @sword, 1}]
  end

  test "check/5 on a map without items: 0x710 before every cell code", %{map: map} = t do
    {p, _state} = in_world!(t, [])
    player = %{live(map, p) | map: "EldPri"}
    assert Zone.ItemUse.check(player, 6, :no_box, %{}, 0) == {:refuse, 0x710, 0xFFFF}
    assert Zone.ItemUse.check(%{player | map: "NoSuchMap"}, 9, :empty, %{}, 0) == {:refuse, 0x710, 0xFFFF}
  end

  test "0x3019 has no effect", t do
    {_p, state} = in_world!(t, [])
    {%{sent: [], state: ^state, closed?: false}, _log} = run(fn -> Zone.ItemUse.packet(state, %ItemUseabortCmd{}) end)
  end

  test "a stored row that differs from the item state closes with one error line; nothing sent", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    Persistence.Repo.active().update_all(Persistence.ItemInstance, set: [lot: 7])

    {%{sent: [], state: ^state, closed?: true}, log} = use_item(state, 0)

    assert [_] =
             Regex.scan(
               ~r/\[error\] Zone: connection closed: item use failed: character \d+, item 3500 in slot 0: the stored item differs from the item state, peer flow-test/,
               log
             )

    assert [_] = Regex.scan(~r/\[error\]/, log)
    assert live(map, p).character.hp == 100
    assert used_rows() == []
  end

  test "result/2 of a hand-built use and a database failure", t do
    {_p, state} = in_world!(t, [{9, 0, @potion, 13}])
    {:ok, instance} = Zone.Items.fetch(state.items, 9, 0)

    {used, effects} = Zone.ItemUse.result(state, {:used, instance, [:healed], "UsePotion", 42})
    assert used.cooldowns == %{"UsePotion" => 42}
    assert {:ok, %{lot: 12}} = Zone.Items.fetch(used.items, 9, 0)

    assert [
             {:send, %ItemUsecompleteCmd{}},
             {:send, %ItemUseAck{error: 0x700, item: @potion, box: 9}},
             {:send, %ItemCellchangeCmd{}},
             {:send, :healed}
           ] = effects

    id = state.items.owner.character_id

    assert Zone.ItemUse.result(state, {:failed, instance, :database}) ==
             {state, [{:close, :error, "item use failed: character #{id}, item 3500 in slot 0: database failure"}]}
  end

  test "0x1803 empties the cooldowns; 0x3015 before the world is ignored", t do
    {_p, state} = in_world!(t, [])
    state = %{state | cooldowns: %{"UsePotion" => 1}}

    assert {%{cooldowns: cooldowns}, [{:perform, {:removal, _request}}]} =
             Zone.Handler.handle_info(state, {:login_completed, {:ok, []}})

    assert cooldowns == %{}

    loading = %{state | step: :loading}
    assert Zone.Handler.handle_packet(loading, %ItemUseReq{slot: 0, box: 9}) == {loading, []}
  end

  test "a dead map instance: :map_lost, a use closes with one line; nothing written", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    dead = %{p | map: dead_pid()}
    {:ok, instance} = Zone.Items.fetch(state.items, 9, 0)

    assert Zone.ItemUse.perform({:use, dead, state.items.owner, 9, {:instance, instance}, %{}}) == {:error, :map_lost}

    {%{sent: [], closed?: true}, log} = use_item(%{state | presence: dead}, 0)
    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance lost, peer flow-test/, log)
    assert stored(p) == [{9, 0, @potion, 13}]
    assert used_rows() == []
  end

  test "a map instance that does not answer: :map_timeout, a use closes with one line; nothing written",
       %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    {:ok, instance} = Zone.Items.fetch(state.items, 9, 0)
    # suspended, not killed: alive, but no answer within :map_call_ms
    Application.put_env(:pinata, :map_call_ms, 50)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    :ok = :sys.suspend(map)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)

    assert Zone.ItemUse.perform({:use, p, state.items.owner, 9, {:instance, instance}, %{}}) == {:error, :map_timeout}

    {%{sent: [], closed?: true}, log} = use_item(state, 0)
    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    refute log =~ "map instance lost"
    :ok = :sys.resume(map)
    assert stored(p) == [{9, 0, @potion, 13}]
    assert used_rows() == []
    assert live(map, p).character.hp == 100
  end

  # The gap of issue 237: the write is committed, then the map instance fails at the heal (TestMapFailure).
  test "the map instance does not answer the heal after the write: the piece stays spent, one warning line",
       %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    Application.put_env(:pinata, :map_call_ms, 300)
    on_exit(fn -> Application.delete_env(:pinata, :map_call_ms) end)
    on_exit(fn -> if Process.alive?(map), do: :sys.resume(map) end)
    silent = %{p | map: TestMapFailure.start(map, :silent)}

    {%{sent: [], closed?: true}, log} = use_item(%{state | presence: silent}, 0)
    :ok = :sys.resume(map)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance did not answer, peer flow-test/, log)
    assert [_] = Regex.scan(~r/peer flow-test/, log)
    assert stored(p) == [{9, 0, @potion, 12}]
    assert used_rows() == [%{"lot_after" => 12}]
    # the heal stayed in the mailbox of the map instance: it happens when the map instance runs again
    assert live(map, p).character.hp == 350
  end

  test "the map instance dies at the heal after the write: the piece stays spent, one warning line",
       %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    dying = %{p | map: TestMapFailure.start(map, :dies)}

    {%{sent: [], closed?: true}, log} = use_item(%{state | presence: dying}, 0)

    assert [_] = Regex.scan(~r/\[warning\] Zone: connection closed: map instance lost, peer flow-test/, log)
    assert [_] = Regex.scan(~r/peer flow-test/, log)
    assert stored(p) == [{9, 0, @potion, 12}]
    assert used_rows() == [%{"lot_after" => 12}]
    assert live(map, p).character.hp == 100
  end

  test "a player no longer on the map: the use is dropped with a debug line; nothing written", %{map: map} = t do
    {p, state} = in_world!(t, [{9, 0, @potion, 13}])
    set_hp(map, p, 100)
    assert {:ok, %Zone.Player{}} = Zone.MapInstance.leave(map, p.handle)

    {%{sent: [], closed?: false}, log} = use_item(state, 0)
    assert [_] = Regex.scan(~r/\[debug\] Zone: item use dropped: not on the map, peer flow-test/, log)
    assert stored(p) == [{9, 0, @potion, 13}]
    assert used_rows() == []
  end
end
