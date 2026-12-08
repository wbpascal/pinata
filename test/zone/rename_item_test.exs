defmodule Zone.RenameItemTest do
  # The rename item flow (Zone.RenameItem) through TestFlow: no map instance and no socket, the flow reads only
  # the item state (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  @moduletag capture_log: true

  import Ecto.Query

  alias Proto.Packets.ItemCellchangeCmd
  alias Proto.Packets.UserConnectionChangeCharIdItemUseAck, as: Ack
  alias Proto.Packets.UserConnectionChangeCharIdItemUseReq, as: Req

  @basic 30_175
  @premium 30_176
  @potion 3500
  @no_row 65_535

  setup do
    repo = Persistence.Repo.active()
    :ok = TestSessions.empty_accounts()
    repo.query!("DELETE FROM game_log")
    Application.put_env(:pinata, :game_log_enabled, true)
    {:ok, account} = Persistence.create_account("renamer", "pw")
    c = Factory.character(account, %{slot: 0, name: "Old1"})
    %{c: c, account: account}
  end

  defp seed(c, slot, item_id, lot) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: lot, attr: nil})
  end

  defp state(c) do
    {:ok, items} = Zone.Items.load(0, c.account_id, c.id)
    %Zone.Handler{checksums: [], step: :in_world, items: items}
  end

  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp use_item(state, slot), do: run(fn -> Zone.RenameItem.packet(state, %Req{slot: slot}) end)

  defp stored(c), do: Persistence.Repo.active().get!(Persistence.Character, c.id)

  defp log_types,
    do: Persistence.Repo.active().all(from(g in Persistence.GameLog, order_by: g.id, select: g.type))

  test "the basic item with lot 1: the cell empties, the right is set, one row", %{c: c} do
    seed(c, 3, @basic, 1)
    {run, log} = use_item(state(c), 3)

    assert run.sent == [
             %ItemCellchangeCmd{exchange: 0x2403, location: 0x2403, item: <<0xFF, 0xFF>>},
             %Ack{error: 0x20B0, used_item_id: @basic}
           ]

    refute run.closed?
    assert Zone.Items.fetch(run.state.items, 9, 3) == {:error, :empty}
    assert Factory.item_instances({:character, c.id}) == []
    assert %{rename_right: true, rename_resets_relations: false} = stored(c)
    assert log_types() == ["rename_right_granted"]
    assert log =~ "[info] Zone: rename right granted: character #{c.id}, item #{@basic}, peer flow-test"
  end

  test "the premium item sets rename_resets_relations", %{c: c} do
    seed(c, 0, @premium, 1)
    {run, _log} = use_item(state(c), 0)
    assert [%ItemCellchangeCmd{}, %Ack{error: 0x20B0, used_item_id: @premium}] = run.sent
    assert %{rename_right: true, rename_resets_relations: true} = stored(c)
  end

  test "lot 2 leaves one", %{c: c} do
    seed(c, 1, @basic, 2)
    {run, _log} = use_item(state(c), 1)

    assert [%ItemCellchangeCmd{exchange: 0x2401, location: 0x2401, item: <<@basic::little-16, 1>>}, %Ack{}] =
             run.sent

    assert Factory.item_instances({:character, c.id}) == [{9, 1, @basic, 1}]
    assert {:ok, %{lot: 1}} = Zone.Items.fetch(run.state.items, 9, 1)
  end

  test "the right already set: 0x20B9, the item stays", %{c: c} do
    seed(c, 0, @basic, 1)

    Persistence.Repo.active().update_all(from(x in Persistence.Character, where: x.id == ^c.id),
      set: [rename_right: true]
    )

    state = state(c)
    {run, log} = use_item(state, 0)
    assert run.sent == [%Ack{error: 0x20B9, used_item_id: @basic}]
    assert run.state == state
    refute run.closed?
    assert Factory.item_instances({:character, c.id}) == [{9, 0, @basic, 1}]
    assert log_types() == []
    assert log =~ "[debug] Zone: rename item refused: character #{c.id} has the rename right"
  end

  test "an empty slot and slot 255: 0x20B3", %{c: c} do
    for slot <- [4, 255] do
      {run, log} = use_item(state(c), slot)
      assert run.sent == [%Ack{error: 0x20B3, used_item_id: 0}]
      refute run.closed?
      assert log =~ "[debug] Zone: rename item refused: no usable item in inventory slot #{slot}"
    end

    assert %{rename_right: false} = stored(c)
  end

  test "an unknown item and an unreadable instance: 0x20B3", %{c: c} do
    seed(c, 0, @no_row, 1)
    seed(c, 1, @basic, 1)
    state = state(c)
    state = %{state | items: %{state.items | cells: Map.put(state.items.cells, {9, 1}, :invalid)}}

    for slot <- [0, 1] do
      {run, _log} = use_item(state, slot)
      assert run.sent == [%Ack{error: 0x20B3, used_item_id: 0}]
    end

    assert %{rename_right: false} = stored(c)
  end

  test "another item: 0x1A78", %{c: c} do
    seed(c, 2, @potion, 1)
    {run, log} = use_item(state(c), 2)
    assert run.sent == [%Ack{error: 0x1A78, used_item_id: 0}]
    assert log =~ "rename item refused: item #{@potion} in inventory slot 2 is no rename item"
    assert Factory.item_instances({:character, c.id}) == [{9, 2, @potion, 1}]
  end

  test "through the handler: 0x20B1 while loading, nothing at login", %{c: c} do
    seed(c, 0, @basic, 1)
    state = state(c)
    {run, log} = run(fn -> Zone.Handler.handle_packet(%{state | step: :loading}, %Req{slot: 0}) end)
    assert run.sent == [%Ack{error: 0x20B1, used_item_id: 0}]
    assert [_] = Regex.scan(~r/\[debug\] Zone: rename item refused: not in the world, peer flow-test/, log)

    login = %Zone.Handler{checksums: []}
    assert Zone.Handler.handle_packet(login, %Req{slot: 0}) == {login, []}

    {run, _log} = run(fn -> Zone.Handler.handle_packet(state, %Req{slot: 0}) end)
    assert [%ItemCellchangeCmd{}, %Ack{error: 0x20B0}] = run.sent
  end

  test "the stored instance gone behind the item state closes with one error line", %{c: c} do
    seed(c, 0, @basic, 1)
    state = state(c)
    Persistence.Repo.active().delete_all(from(i in Persistence.ItemInstance, where: i.character_id == ^c.id))

    {run, log} = use_item(state, 0)
    assert run.closed?
    assert run.sent == []

    assert log =~
             "[error] Zone: connection closed: rename item use failed: character #{c.id}, the stored item differs from the item state"

    assert length(String.split(log, "[error]")) == 2
    assert %{rename_right: false} = stored(c)
  end

  test "a database failure closes the connection", %{c: c} do
    seed(c, 0, @basic, 1)
    state = state(c)
    repo = Persistence.Repo.active()
    repo.query!("ALTER TABLE characters RENAME TO characters_off")
    on_exit(fn -> Persistence.Repo.active().query!("ALTER TABLE characters_off RENAME TO characters") end)

    {run, log} = use_item(state, 0)
    assert run.closed?
    assert log =~ "rename item use failed: character #{c.id}, database failure"
  end

  test "result/2 of a character that is gone", %{c: c} do
    seed(c, 0, @basic, 1)
    state = state(c)
    {:ok, instance} = Zone.Items.fetch(state.items, 9, 0)

    assert Zone.RenameItem.result(state, {:failed, instance, :not_found}) ==
             {state, [{:close, :error, "rename item use failed: character #{c.id}, character not found"}]}
  end
end
