defmodule RenameRightTest do
  # End-to-end over real sockets: the rename item in the world (0xB410, Zone.RenameItem), the rename right on the
  # character list (0x0C14) and the rename by the right (0xB409) (docs/technical/flows/character-rename.md). No
  # capture holds 0xB410 or 0xB413: the bytes come from the layouts (pdb2016).
  use ExUnit.Case, async: false
  import TestDriver, only: [in_world: 4, endpoints: 0, wait_until: 1, leave!: 1]

  @moduletag capture_log: true

  alias Proto.Packets.UserLoginworldAck

  @basic 30_175
  @premium 30_176
  @potion 3500

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    :ok
  end

  defp seed(c, slot, item_id) do
    :stored =
      Factory.item_instance(%{owner: {:character, c.id}, box: 9, slot: slot, item_id: item_id, lot: 1, attr: nil})
  end

  defp send!(client, body) do
    {:ok, client} = TestClient.send_raw(client, body)
    client
  end

  # the next body that is not a heartbeat request of the server
  defp next!(client) do
    case TestClient.recv_raw(client) do
      {:ok, <<0x04, 0x08>>, client} -> next!(client)
      {:ok, body, client} -> {body, client}
    end
  end

  defp use_item(zone, slot), do: zone |> send!(<<0x10, 0xB4, slot>>) |> next!()

  defp pad(name), do: String.pad_trailing(name, 20, <<0>>)

  defp list(wm) do
    wm = send!(wm, <<0x1F, 0x0C, 0>>)
    assert {:ok, %UserLoginworldAck{avatars: [a]}, wm} = TestClient.recv(wm)
    {{a.name, a.need_change_id, a.change_id_init, a.change_id_row_no}, wm}
  end

  defp change_id(wm, slot, name), do: wm |> send!(<<0x09, 0xB4, slot, pad(name)::binary>>) |> next!()

  defp types(c) do
    Persistence.Repo.active().query!("SELECT type FROM game_log WHERE character_id = #{c.id} ORDER BY id").rows
    |> List.flatten()
  end

  defp stored(c), do: Persistence.Repo.active().get!(Persistence.Character, c.id)

  test "use the item, back to the list, rename, the right is gone" do
    c = TestDriver.account("renamer", "Old1")
    seed(c, 0, @basic)
    p = in_world(endpoints(), "renamer", "Old1", wm_burst: true)

    {body, zone} = use_item(p.zone, 0)
    assert body == <<0x01, 0x30, 0x00, 0x24, 0x00, 0x24, 0xFF, 0xFF>>
    {body, zone} = next!(zone)
    assert body == <<0x13, 0xB4, 0xB0, 0x20, 0xDF, 0x75>>

    wm = send!(p.wm, <<0x18, 0x0C, 1>>)
    {avatar, wm} = list(wm)
    assert avatar == {"Old1", 1, 0, 1}

    {body, wm} = change_id(wm, 0, "New1")
    assert body == <<0x0C, 0xB4, 0xC0, 0x20, 0, pad("New1")::binary>>
    {avatar, wm} = list(wm)
    assert avatar == {"New1", 0, 0x64, 0}

    {body, wm} = change_id(wm, 0, "New2")
    assert body == <<0x0C, 0xB4, 0xC3, 0x20, 0, pad("New2")::binary>>

    assert Enum.filter(types(c), &(&1 in ["rename_right_granted", "character_renamed"])) ==
             ["rename_right_granted", "character_renamed"]

    leave!([%{p | zone: zone, wm: wm}])
  end

  test "the premium item: the list shows bInit 1, the rename clears both columns" do
    c = TestDriver.account("renamer", "Old1")
    seed(c, 0, @premium)
    p = in_world(endpoints(), "renamer", "Old1", wm_burst: true)

    {<<0x01, 0x30, _::binary>>, zone} = use_item(p.zone, 0)
    {body, zone} = next!(zone)
    assert body == <<0x13, 0xB4, 0xB0, 0x20, 0xE0, 0x75>>

    wm = send!(p.wm, <<0x18, 0x0C, 1>>)
    {avatar, wm} = list(wm)
    assert avatar == {"Old1", 1, 1, 1}

    {<<0x0C, 0xB4, 0xC0, 0x20, _::binary>>, wm} = change_id(wm, 0, "New1")
    assert %{name: "New1", rename_right: false, rename_resets_relations: false} = stored(c)
    leave!([%{p | zone: zone, wm: wm}])
  end

  test "each refusal code of 0xB410" do
    c = TestDriver.account("renamer", "Old1")
    seed(c, 0, @basic)
    seed(c, 1, @premium)
    seed(c, 2, @potion)
    p = in_world(endpoints(), "renamer", "Old1", wm_burst: true)

    {body, zone} = use_item(p.zone, 5)
    assert body == <<0x13, 0xB4, 0xB3, 0x20, 0, 0>>
    {body, zone} = use_item(zone, 2)
    assert body == <<0x13, 0xB4, 0x78, 0x1A, 0, 0>>
    {body, zone} = use_item(zone, 0)
    assert body == <<0x01, 0x30, 0x00, 0x24, 0x00, 0x24, 0xFF, 0xFF>>
    {body, zone} = next!(zone)
    assert body == <<0x13, 0xB4, 0xB0, 0x20, 0xDF, 0x75>>
    {body, zone} = use_item(zone, 1)
    assert body == <<0x13, 0xB4, 0xB9, 0x20, 0xE0, 0x75>>

    assert Factory.item_instances({:character, c.id}) == [{9, 1, @premium, 1}, {9, 2, @potion, 1}]
    leave!([%{p | zone: zone}])
  end

  test "0x20B1 in the loading step" do
    c = TestDriver.account("renamer", "Old1")
    seed(c, 0, @basic)
    p = in_world(endpoints(), "renamer", "Old1", complete: false)

    {body, zone} = use_item(p.zone, 0)
    assert body == <<0x13, 0xB4, 0xB1, 0x20, 0, 0>>
    assert %{rename_right: false} = stored(c)
    leave!([%{p | zone: zone}])
  end
end
