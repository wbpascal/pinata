defmodule Zone.RemovalTest do
  # The removal flow (Zone.Removal) called directly: the test process is the connection, a map instance RouN of
  # world 200, TestFlow runs the effects. No sockets and no TestClock: the timer of perform/1 would go to the test
  # process. An end time in 2020 is expired, one in 2099 is not (docs/technical/flow-modules.md, "Testing a flow").
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets.BriefinfoUnequipCmd
  alias Proto.Packets.ItemAttr
  alias Zone.Items

  @moduletag capture_log: true

  # LeatherBoots (class boot, worn in slot 21), a KQ potion (KQItem 1), a plain potion, the KQ weapon
  @boots 0
  @kq_potion 3203
  @potion 3501
  @kq_weapon 137
  @no_row 65_535

  @past ~N[2020-01-01 00:00:00]
  @future ~N[2099-01-01 00:00:00]

  setup do
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    {:ok, uid} = Persistence.create_account("removal", "pw")
    map = start_supervised!({Zone.MapInstance, {200, "RouN", System.fetch_env!("PINATA_TEST_DATA_DIR")}}, id: "RouN")
    %{uid: uid, map: map}
  end

  # -- helpers

  defp boots_attr(end_time) do
    {:ok, bytes} = ItemAttr.encode(%{ItemAttr.default(:boot) | end_time: end_time})
    bytes
  end

  # A character with the items (`{box, slot, item_id, lot}` or with the attribute bytes), entered and in the world.
  # `conn` is the process that gets the packets of the map instance.
  defp in_world!(uid, items, attrs \\ %{}, conn \\ self()) do
    attrs = Map.merge(%{world_id: 200, name: "Remov1", hp: 633, sp: 738, level: 33, class: 1}, attrs)
    c = Factory.character(uid, attrs)

    for seed <- items do
      {box, slot, item_id, lot, attr} =
        case seed do
          {box, slot, item_id, lot} -> {box, slot, item_id, lot, nil}
          {_box, _slot, _item_id, _lot, _attr} = full -> full
        end

      :stored =
        Factory.item_instance(%{
          owner: {:character, c.id},
          box: box,
          slot: slot,
          item_id: item_id,
          lot: lot,
          attr: attr
        })
    end

    entry = %Cluster.Reservation.Entry{
      kind: :first_entry,
      world_no: 200,
      user_no: uid,
      character_id: c.id,
      name: attrs.name,
      map: "RouN"
    }

    assert {:ok, %Zone.Presence{} = p, %Zone.Player{}, %Zone.Items{} = loaded} =
             Zone.Presence.enter(entry, "127.0.0.1", conn)

    assert {:ok, _packets} = Zone.Presence.login_complete(p)
    {p, %Zone.Handler{checksums: [], step: :in_world, presence: p, items: loaded, session: self()}}
  end

  defp run(fun) do
    log = TestLog.capture(fn -> send(self(), {:run, TestFlow.run(fun.())}) end)
    assert_received {:run, run}
    {run, log}
  end

  defp hex(packets), do: packets |> Enum.map(&Proto.encode/1) |> IO.iodata_to_binary() |> Base.encode16(case: :lower)
  defp stored(p), do: Factory.item_instances({:character, p.character_id})
  defp live(map, %Zone.Presence{handle: h}), do: Map.fetch!(:sys.get_state(map).players, h)
  defp worn(map, p), do: map |> live(p) |> Map.fetch!(:equipment) |> Persistence.Equipment.worn()

  defp log_rows(type) do
    Persistence.Repo.active().all(
      from(g in Persistence.GameLog, where: g.type == ^type, order_by: g.id, select: {g.item_key, g.details})
    )
  end

  # a loaded item state of hand-made rows
  defp items(rows) do
    owner = %{world_id: 200, account_id: 1, character_id: 1}

    rows =
      for {{box, slot, item_id, expires_at}, key} <- Enum.with_index(rows, 1) do
        %{
          key: key,
          box: box,
          slot: slot,
          item_id: item_id,
          lot: 1,
          upgrade: 0,
          expires_at: expires_at,
          attributes: %{}
        }
      end

    Items.new(owner, %{cen: 0, hp_stones: 0, sp_stones: 0, instances: rows})
  end

  defp open_storage(items, rows) do
    rows =
      for {box, slot, item_id, expires_at} <- rows do
        %{
          key: 100 + slot,
          box: box,
          slot: slot,
          item_id: item_id,
          lot: 1,
          upgrade: 0,
          expires_at: expires_at,
          attributes: %{}
        }
      end

    Items.open_storage(items, %{cen: 0, instances: rows})
  end

  defp account_items(uid) do
    Persistence.Repo.active().all(
      from(i in Persistence.ItemInstance,
        where: i.account_id == ^uid and is_nil(i.character_id),
        order_by: [i.box, i.slot],
        select: {i.box, i.slot, i.item_id, i.lot}
      )
    )
  end

  defp slots(instances), do: Enum.map(instances, &{&1.box, &1.slot})

  # -- the rules (pure)

  @at ~U[2020-01-01 00:00:30Z]

  describe "expired/2" do
    test "compares by the minute: the same minute is not expired, the minute before is" do
      state = items([{9, 0, @boots, @at}])
      minute = DateTime.to_unix(@at) |> div(60) |> Kernel.*(60)
      assert Zone.Removal.expired(state, minute + 59) == []
      assert slots(Zone.Removal.expired(state, minute + 60)) == [{9, 0}]
    end

    test "an instance without an end time never expires; the order is box 9, 8, 6" do
      state =
        items([
          {8, 21, @boots, @at},
          {9, 5, @boots, @at},
          {9, 2, @boots, @at},
          {9, 7, @boots, nil},
          {9, 9, @no_row, @at}
        ])
        |> open_storage([{6, 3, @boots, @at}])

      assert slots(Zone.Removal.expired(state, 1_900_000_000)) == [{9, 2}, {9, 5}, {8, 21}, {6, 3}]
    end

    test "an :unknown cell is ignored" do
      state = items([{9, 9, @no_row, @at}])
      assert state.cells[{9, 9}] == :unknown
      assert Zone.Removal.expired(state, 1_900_000_000) == []
    end
  end

  describe "kq/1" do
    test "the KQ items of boxes 9 and 8; not box 6, not a plain item" do
      state =
        items([
          {9, 1, @kq_potion, nil},
          {9, 0, @potion, nil},
          {8, 12, @kq_weapon, nil},
          {6, 3, @kq_potion, nil}
        ])

      assert slots(Zone.Removal.kq(state)) == [{9, 1}, {8, 12}]
    end
  end

  # -- the timer

  describe "timer/1" do
    test "nothing expired: nothing sent, nothing logged, the state unchanged", ctx do
      {p, state} =
        in_world!(ctx.uid, [{9, 0, @boots, 1, boots_attr(@future)}, {9, 1, @potion, 5}])

      before = stored(p)
      {run, log} = run(fn -> Zone.Removal.timer(state) end)
      assert {run.sent, run.closed?, log} == {[], false, ""}
      assert run.state == state
      assert stored(p) == before
    end

    test "an expired item of the inventory: 0x3001, the row gone, one game log row", ctx do
      {p, state} = in_world!(ctx.uid, [{9, 27, @boots, 1, boots_attr(@past)}])
      key = Persistence.Repo.active().one!(from(i in Persistence.ItemInstance, select: i.id))

      {run, log} = run(fn -> Zone.Removal.timer(state) end)
      assert hex(run.sent) == "01301b241b24ffff"
      assert Items.fetch(run.state.items, 9, 27) == {:error, :empty}
      assert stored(p) == []
      assert [{^key, %{"box" => 9, "slot" => 27, "expires_at" => _}}] = log_rows("item_expired")

      assert log =~
               "[debug] Zone: items expired: character #{p.character_id}, 1 item instances, peer flow-test"
    end

    test "an expired worn item: 0x3002, the look on the map instance, a brief to the player in sight", ctx do
      parent = self()
      forward = spawn_link(fn -> forward(parent) end)
      {:ok, uid2} = Persistence.create_account("removal2", "pw")
      {_p2, _state2} = in_world!(uid2, [], %{name: "Remov2"}, forward)
      {p, state} = in_world!(ctx.uid, [{8, 21, @boots, 1, boots_attr(@past)}])
      assert Enum.any?(worn(ctx.map, p), &(&1.slot == 21))
      flush()

      {run, _log} = run(fn -> Zone.Removal.timer(state) end)
      assert hex(run.sent) == "02301520" <> "15ffff"
      assert stored(p) == []
      refute Enum.any?(worn(ctx.map, p), &(&1.slot == 21))

      assert_receive {:second, {:cluster, {:packets, [%BriefinfoUnequipCmd{handle: handle, slot: 21}]}}}
      assert handle == p.handle
    end

    test "the account storage: not removed while closed, removed once open", ctx do
      {p, state} = in_world!(ctx.uid, [])

      :stored =
        Factory.item_instance(%{
          owner: {:account, ctx.uid},
          world_id: 200,
          box: 6,
          slot: 3,
          item_id: @boots,
          lot: 1,
          attr: boots_attr(@past)
        })

      {run, _log} = run(fn -> Zone.Removal.timer(state) end)
      assert run.sent == []
      assert account_items(ctx.uid) == [{6, 3, @boots, 1}]

      {:ok, loaded} = Persistence.load_account_storage(200, ctx.uid)
      state = %{state | items: Items.open_storage(state.items, loaded)}
      {run, _log} = run(fn -> Zone.Removal.timer(state) end)
      assert hex(run.sent) == "0130031803" <> "18ffff"
      assert account_items(ctx.uid) == []
      assert [{_key, %{"box" => 6, "slot" => 3}}] = log_rows("item_expired")
      assert p.character_id
    end

    test "a stored row that differs closes the connection and removes nothing", ctx do
      {p, state} =
        in_world!(ctx.uid, [{9, 0, @boots, 1, boots_attr(@past)}, {9, 1, @boots, 1, boots_attr(@past)}])

      {1, _} =
        Persistence.Repo.active().delete_all(from(i in Persistence.ItemInstance, where: i.slot == 0))

      {run, log} = run(fn -> Zone.Removal.timer(state) end)
      assert {run.closed?, run.sent} == {true, []}

      assert log =~
               "[error] Zone: connection closed: item expiry failed: character #{p.character_id}, " <>
                 "the stored items differ from the item state, peer flow-test"

      assert stored(p) == [{9, 1, @boots, 1}]
      assert log_rows("item_expired") == []
    end

    test "a step other than :in_world ends the timer chain" do
      state = %Zone.Handler{checksums: [], step: :loading, expiry_timer?: true}
      assert {%{expiry_timer?: false}, []} = Zone.Handler.handle_info(state, {:timer, :expiry})
    end
  end

  # -- the login

  describe "login_complete/1" do
    test "arms the timer once: the request says whether to arm", ctx do
      {_p, state} = in_world!(ctx.uid, [])

      assert {%{expiry_timer?: true}, [{:perform, {:removal, {:login, _p, _items, true}}}]} =
               Zone.Removal.login_complete(state)

      assert {%{expiry_timer?: true}, [{:perform, {:removal, {:login, _p, _items, false}}}]} =
               Zone.Removal.login_complete(%{state | expiry_timer?: true})
    end

    test "a state without item state does nothing" do
      state = %Zone.Handler{checksums: []}
      assert {^state, []} = Zone.Removal.login_complete(state)
    end

    test "the KQ items of the inventory and the equipment go, the rest stays", ctx do
      {p, state} =
        in_world!(ctx.uid, [
          {9, 0, @kq_potion, 50},
          {9, 1, @kq_potion, 40},
          {9, 3, @potion, 10},
          {8, 12, @kq_weapon, 1}
        ])

      :stored =
        Factory.item_instance(%{
          owner: {:account, ctx.uid},
          world_id: 200,
          box: 6,
          slot: 3,
          item_id: @kq_potion,
          lot: 20,
          attr: nil
        })

      {run, log} = run(fn -> Zone.Handler.handle_info(state, {:login_completed, {:ok, []}}) end)

      assert hex(run.sent) == "013000240024ffff" <> "013001240124ffff" <> "02300c200cffff"

      assert run.state.expiry_timer?
      assert stored(p) == [{9, 3, @potion, 10}]
      assert account_items(ctx.uid) == [{6, 3, @kq_potion, 20}]
      assert length(log_rows("kq_item_removed")) == 3
      assert log =~ "[debug] Zone: KQ items removed: character #{p.character_id}, 3 item instances, peer flow-test"
    end
  end

  # -- the results

  describe "result/2" do
    test "the failures of both kinds and :nothing" do
      state = %Zone.Handler{checksums: []}
      assert {^state, []} = Zone.Removal.result(state, :nothing)

      for {kind, what} <- [expired: "item expiry", kq: "KQ item removal"],
          {reason, text} <- [mismatch: "the stored items differ from the item state", database: "database failure"] do
        assert {^state, [{:close, :error, line}]} = Zone.Removal.result(state, {:failed, kind, 7, reason})
        assert line == "#{what} failed: character 7, #{text}"
      end
    end

    test "a map instance that was lost closes the connection" do
      state = %Zone.Handler{checksums: []}

      assert {_state, [{:close, :warning, "map instance lost"}]} =
               Zone.Handler.handle_info(state, {:removal, {:error, :map_lost}})
    end
  end

  defp forward(parent) do
    receive do
      msg ->
        send(parent, {:second, msg})
        forward(parent)
    end
  end

  defp flush do
    receive do
      _msg -> flush()
    after
      50 -> :ok
    end
  end
end
