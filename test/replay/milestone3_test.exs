# Stand-ins for the packets nobody defines yet: the `:absent` deferral needs a module with `opcode/0`. The names are
# the official ones of docs/protocol/opcodes.json.
defmodule Replay.Milestone3Test.Unbuilt.CharFamechangeCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x106F
end

defmodule Replay.Milestone3Test.Unbuilt.CharUseitemMinimonUseBroadCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x112C
end

defmodule Replay.Milestone3Test.Unbuilt.BriefinfoAbstateChangeCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x1C18
end

defmodule Replay.Milestone3Test.Unbuilt.BriefinfoAbstateChangeListCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x1C19
end

defmodule Replay.Milestone3Test.Unbuilt.ActScriptMsgCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2079
end

defmodule Replay.Milestone3Test.Unbuilt.BatTargetinfoCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2402
end

defmodule Replay.Milestone3Test.Unbuilt.BatExpgainCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x240B
end

defmodule Replay.Milestone3Test.Unbuilt.BatLevelupCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x240C
end

defmodule Replay.Milestone3Test.Unbuilt.BatSumeonelevelupCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x240D
end

defmodule Replay.Milestone3Test.Unbuilt.BatAbstatesetCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2427
end

defmodule Replay.Milestone3Test.Unbuilt.BatAbstateinformCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2429
end

defmodule Replay.Milestone3Test.Unbuilt.BatSkillbashCastSucAck do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2435
end

defmodule Replay.Milestone3Test.Unbuilt.BatCeaseFireCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x243D
end

defmodule Replay.Milestone3Test.Unbuilt.BatFamegainCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2446
end

defmodule Replay.Milestone3Test.Unbuilt.BatSwingStartCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2447
end

defmodule Replay.Milestone3Test.Unbuilt.BatSwingDamageCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2448
end

defmodule Replay.Milestone3Test.Unbuilt.BatSomeoneswingDamageCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2449
end

defmodule Replay.Milestone3Test.Unbuilt.BatPkinpkfieldWmsCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x244A
end

defmodule Replay.Milestone3Test.Unbuilt.BatSkillbashHitObjStartCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x244E
end

defmodule Replay.Milestone3Test.Unbuilt.BatSomeoneskillbashHitObjStartCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x244F
end

defmodule Replay.Milestone3Test.Unbuilt.BatSkillbashHitDamageCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2452
end

defmodule Replay.Milestone3Test.Unbuilt.BatSkillbashHitBlastCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x2457
end

defmodule Replay.Milestone3Test.Unbuilt.QuestScriptCmdReq do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x4401
end

defmodule Replay.Milestone3Test.Unbuilt.SkillEmpowpointCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x4810
end

defmodule Replay.Milestone3Test.Unbuilt.KqListAddAck do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x581D
end

defmodule Replay.Milestone3Test.Unbuilt.KqListDeleteAck do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x581E
end

defmodule Replay.Milestone3Test.Unbuilt.KqJoiningAlarmEndCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x5825
end

defmodule Replay.Milestone3Test.Unbuilt.CtSetCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x6004
end

defmodule Replay.Milestone3Test.Unbuilt.AnnounceW2cCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0x6402
end

defmodule Replay.Milestone3Test.Unbuilt.GambleExchangecoinChangeCmd do
  @spec opcode() :: 0..0xFFFF
  def opcode, do: 0xBC05
end

defmodule Replay.Milestone3Test do
  # The harness swaps the global clock source and the setups write the database, so it cannot run async.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets, as: P

  alias Replay.Milestone3Test.Unbuilt, as: U

  @moduletag capture_log: true

  # The client opcodes of milestone 3 (issue 167, point 3): the NPC click, the menu answers and the end of trade,
  # buy, sell, drop, pick-up, move, split, equip, ring equip, unequip, use, use abort, deposit, withdraw, auto-arrange,
  # storage close, buy-back and the soul stones (buy and use, HP and SP). No item replay leaves one of them unsent or
  # replaces it.
  @item_opcodes [0x200A, 0x200B, 0x201D, 0x3C02, 0x3003, 0x3006, 0x3007, 0x3009, 0x300B, 0x300D, 0x300F, 0x3010, 0x3012] ++
                  [0x3015, 0x3019, 0x301C, 0x301E, 0x304A, 0x304D, 0x3059, 0x5001, 0x5002, 0x5007, 0x5009]

  defp read(name), do: "transcripts/#{name}.txt" |> Path.expand(__DIR__) |> Replay.Transcript.read!()

  defp replay(name, setup, stop, opts) do
    apply(Replay.Setups, setup, [])
    transcript = read(name)
    deferrals = opts[:deferrals] ++ from_notices(transcript) ++ box_12(transcript) ++ admin_levels(transcript)

    Replay.assert_sent(transcript, @item_opcodes, deferrals: deferrals, stop: stop)

    Replay.assert_replay(transcript,
      stop: stop,
      endpoints: Replay.Topology.endpoints(),
      deferrals: deferrals,
      late_ms: opts[:late_ms] || 0
    )
  end

  @from "the address of the capture's client in the \"From\" notice; the rebuild sends the address of the test client. No milestone removes it"

  # the "From <address>" notices of the map entries of a GM (0x2011, text starting with "From ")
  defp from_notices(transcript) do
    indices =
      for %{dir: :server, opcode: 0x2011, payload: <<_unused, _len, "From ", _::binary>>, index: i} <-
            transcript.packets,
          do: i

    if indices == [], do: [], else: [{:payload, indices, P.ActNoticeCmd, :all, 2, @from}]
  end

  @box_12 "box 12 of 0x1047: the mini-house items (the mushroom house 31000, furniture) are not loaded; the rebuild sends no box 12, as the original for an empty box (mini-house)"

  # the 0x1047 of box 12 (the mini-house items)
  defp box_12(transcript) do
    indices =
      for %{dir: :server, opcode: 0x1047, payload: <<_count, 12, _::binary>>, index: i} <- transcript.packets, do: i

    if indices == [], do: [], else: [{:absent, indices, 11, @box_12}]
  end

  @admin_race "order race of the original: &adminlevel sent right after 0x1803 is answered inside the 0x1803 burst; the rebuild answers after it (test/gm_command_test.exs)"

  # the client's &adminlevel after each 0x1803 of a GM and its answer "Admin level is <n>" on the same connection
  defp admin_levels(transcript) do
    packets = transcript.packets

    for %{dir: :client, opcode: 0x2001, payload: <<_count, _len, "&adminlevel">>, conn: conn, index: i} <- packets,
        answer = Enum.find(packets, &(&1.index > i and &1.conn == conn and &1.opcode == 0x2011 and admin?(&1.payload))),
        answer != nil,
        do: {:unsent, i, [answer.index], 2, @admin_race}
  end

  defp admin?(<<_unused, _len, "Admin level is ", _::binary>>), do: true
  defp admin?(_payload), do: false

  # The placeholders of a map entry and the monsters of the map, as in test/replay/milestone2_test.exs.
  @entry [
    {:payload, P.CharOptionImproveGetShortcutdataCmd, :all, 4,
     "the stored shortcut bar of the captured character (shortcuts); the placeholder sends an empty list"},
    {:payload, P.CharOptionImproveGetKeymapCmd, :all, 6,
     "the stored key map of the captured character (options); the placeholder sends an empty list"},
    {:payload, P.CharOptionImproveGetGameoptionCmd, :all, 6,
     "the stored game options of the captured character (options); the placeholder sends an empty list"},
    {:payload, P.CharClientBaseCmd, :fame, 4, "fame has no column yet; the rebuild sends 0"},
    {:payload, P.QuestResetTimeClientCmd, :all, 5, "the quest reset times (quests); the rebuild sends 0"},
    {:payload, P.CharClientSkillCmd, :all, 4, "the skills of the captured character (skills)"},
    {:payload, P.CharClientCoininfoCmd, :exchangeable, 11,
     "the exchangeable coins of the captured characters (coins); the placeholder sends the value of idle_in_world"},
    {:payload, P.CharMysteryvaultUiStateCmd, :state, 11,
     "the mystery vault window state of the captured characters (mystery vault); the placeholder sends 0"},
    {:payload, P.MapLoginAck, :param, 4,
     "the parameter block (parameters); the rebuild sends stored HP and SP as maxima"},
    {:payload, P.CharOptionGetShortcutsizeAck, :all, 6,
     "the stored shortcut sizes of the captured character (options)"},
    {:payload, P.CharOptionGetWindowposAck, :all, 6, "the stored window positions of the captured character (options)"},
    {:payload, P.CharStatRemainpointCmd, :remain, 4, "the unspent stat points of the captured character (stat points)"},
    {:payload, P.CharChangeparamchangeCmd, [:params, :value], 4,
     "the parameter values (parameters); the rebuild sends stored HP and SP and 0 elsewhere"},
    {:payload, P.KqJoiningAlarmList, :all, 10, "the Kingdom Quests open to join (Kingdom Quest)"},
    {:payload, P.CharClientNewbieGuideViewListCmd, :all, 11, "the newbie guides the captured character has seen"},
    {:mobs,
     %{
       appear: [{P.BriefinfoRegenmobCmd, :handle, :mob_id}],
       lists: [{P.BriefinfoMobCmd, :mobs, :handle, :mob_id, 28}],
       gone: [{P.BriefinfoBriefinfodeleteCmd, :handle}],
       about: [{P.ActSomeonemovewalkCmd, :handle}, {P.ActSomeonemoverunCmd, :handle}, {P.ActSomeonestopCmd, :handle}],
       npc?: &__MODULE__.npc?/2
     }, 4, "the monsters of the map and their moves (mobs); the NPC elements of 0x1C09 are compared"}
  ]

  @doc false
  @spec npc?(String.t() | nil, non_neg_integer()) :: boolean()
  def npc?(map, mob_id) do
    Enum.any?(GameData.lookup(GameData.ShineNpc, :map, map), fn row ->
      Enum.any?(GameData.lookup(GameData.MobInfo, :inx_name, row.mob_name), &(&1.id == mob_id))
    end)
  end

  @seeded "the exception of ADR 0008 (issue 167, point 6): the setup seeds the outcome of &levelup 3 at 30 s (level 8, HP 140, SP 165); this field shows the state before it (level 5, HP 28, SP 78)"
  @target "0x2402 target info, the answer to the target select 0x2401 (combat); the 0x2401 is sent as captured and the rebuild drops it"
  @cease_fire "0x243D cease fire after the click on an NPC (combat)"
  @quest_dialog "Blacksmith James (issue 167, point 13): the original answers the click with the quest dialog 0x4401 (quests)"
  @ui_state "0x4026, the answer to the UI state save 0x4025 (options); the 0x4025 is sent as captured and the rebuild drops it"

  # The deferrals of this capture alone, by transcript index.
  @buy_equip_storage_sell [
    {:unsent, 44, [46], 2,
     "order race of the original: its 0x7C07 comes between 0x7005 and 0x700D; the rebuild answers in request order (test/map_entry_test.exs)"},
    {:unsent, 48, [63, 64, 114, 115], 10,
     "order race of the original (its 0x581C comes after the WorldManager burst) and the Kingdom Quest list 0x581D (Kingdom Quest); the answer is checked by test/map_entry_test.exs"},
    {:unsent, 54, [116], 2,
     "order race of the original: 0x302C sent before the end of the 0x1803 burst is answered inside it; the rebuild answers after it (test/map_entry_test.exs)"},
    {:payload, [14], P.UserLoginworldAck, [:avatars, :level], 4, @seeded},
    {:payload, [24], P.CharClientBaseCmd, :level, 4, @seeded},
    {:payload, [24], P.CharClientBaseCmd, :hp, 4, @seeded},
    {:payload, [24], P.CharClientBaseCmd, :sp, 4, @seeded},
    {:payload, [120], P.BatHpchangeCmd, :hp, 4, @seeded},
    {:payload, [121], P.BatSpchangeCmd, :sp, 4, @seeded},
    {:unsent, 148, Enum.to_list(149..166) ++ [168, 169, 170], 4,
     "the exception of ADR 0008 (issue 167, point 6): &levelup 3 and its packets (three times 0x240C, 0x4810, 0x105B, 0x2446, 0x106F, 0xBC05, then 0x1035, 0x240E, 0x240F); the setup seeds its outcome (GM commands, stats)"},
    {:absent, [101, 102, 117, 118], 4,
     "the abstates of the captured character at the map entry: 0x242A, 0x2429 and their 0x1C18 (abstates)"},
    {:absent, [133], 4, "the reset 0x2428 of abstate 291 (abstates)"},
    {:absent, [134, 207, 208, 379, 380], 4,
     "the late 0x1035 of the abstate reset and the once-a-minute 0x1035 (parameters, regeneration); the built one at 119 stays"},
    {:absent, [183, 269, 277], 4, "0x1035 after an equip or unequip (issue 167: parameters)"},
    {:absent, [138], 4, "0x106F fame after a purchase (fame); Zone.ShopTrade does not send it"},
    {:absent, [139], 11, "0xBC04 gamble coins after a purchase (coins); Zone.ShopTrade does not send it"},
    {:absent, [128, 236, 324, 349], 4, @target},
    {:absent, [130, 238, 326, 351], 4, @cease_fire},
    {:absent, [129, 350], 5, @quest_dialog},
    {:extra, P.ActNpcmenuopenReq, 5,
     "Blacksmith James (issue 167, point 13): without quests the rebuild answers the click with the NPC menu 0x201C where the capture has 0x4401; the 0x201C of the storage keeper (237) and of the item merchant (325) are compared"},
    {:absent, [172, 173, 176], 6, @ui_state},
    {:payload, [241, 242, 243, 244], P.MenuOpenstorageCmd, :page, 3,
     "the rebuild sends the four 0x3C08 in page order 0 to 3, the capture has the order of the original's database answers (2, 3, 0, 1); the four pages are empty, every other byte is compared. No milestone removes it"},
    {:absent, [261, 262, 264, 270], 10, "the Kingdom Quest notices 0x581F, 0x581D and 0x5824 (Kingdom Quest)"},
    {:absent, [293], 4,
     "0x1C0E of handle 14204, an object never shown on this connection (no mob or NPC of the map; mobs)"}
  ]

  # zone#1 is Test2 (admin level 100) in RouN, up to the replay cut before the first Slime. Played and compared: the
  # purchase of the weapon 751 at Blacksmith James (0x3003 at 136: 0x1033, 0x3001, 0x3004), the equip (0x300F at 179
  # and 273: 0x3002, 0x3001, 0x3011) and the unequip (0x3012 at 265), the storage keeper (0x200A at 234, 0x201C,
  # 0x201D, four 0x3C08), three moves into the account storage (0x300B at 245, 249, 253: two 0x3001 and 0x300C each)
  # and its close 0x304D, the item merchant (0x201C, 0x3C0B at 328), James again (0x3C09 at 353) and two sales
  # (0x3006 at 355 and 360: 0x1033, 0x3001, 0x305C with the buy-back handles 0 and 1, 0x3005). The runs between the
  # NPCs bring NPCs into and out of sight on the tick (late_ms: 200, as in walk-run-portals).
  test "26_11_15_buy-equip-storage-sell",
    do:
      replay(
        "26_11_15_buy-equip-storage-sell",
        :buy_equip_storage_sell,
        {:cut, 105,
         "before the first Slime (issue 167, point 1): the soul stones of this capture depend on combat damage and the drop is random (combat, milestone 4)"},
        deferrals: @entry ++ @buy_equip_storage_sell,
        late_ms: 200
      )

  # the indices of the server packets with one of the opcodes, without `except`
  defp server(transcript, opcodes, except \\ []) do
    for %{dir: :server, opcode: opcode, index: i} <- transcript.packets, opcode in opcodes, i not in except, do: i
  end

  defp admin_id, do: Persistence.Repo.active().one!(from a in "accounts", where: a.name == "admin", select: a.id)

  # The map-entry placeholders and the monsters, as in milestone2_test.exs (docs/technical/testing.md, "Deferrals of
  # idle_in_world").
  @scenario46_entry [
    {:payload, P.CharOptionImproveGetShortcutdataCmd, :all, 4,
     "the stored shortcut bar of the captured character (shortcuts); the placeholder sends an empty list"},
    {:payload, P.CharOptionImproveGetKeymapCmd, :all, 6,
     "the stored key map of the captured character (options); the placeholder sends an empty list"},
    {:payload, P.CharOptionImproveGetGameoptionCmd, :all, 6,
     "the stored game options of the captured character (options); the placeholder sends an empty list"},
    {:payload, P.CharClientBaseCmd, :fame, 4, "fame has no column yet; the rebuild sends 0"},
    {:payload, P.CharClientBaseCmd, :stat_distribute, 4, "stat distribution has no column yet; the rebuild sends 0"},
    {:payload, P.CharClientQuestReadCmd, :all, 5, "the read quests of the captured character (quests)"},
    {:payload, P.QuestResetTimeClientCmd, :all, 5, "the quest reset times (quests); the rebuild sends 0"},
    {:payload, P.CharClientSkillCmd, :all, 4, "the skills of the captured character (skills)"},
    {:payload, P.CharClientPassiveCmd, :all, 4, "the passive skills of the captured character (passives)"},
    {:payload, P.CharClientChartitleCmd, :all, 6, "the titles of the captured character (titles)"},
    {:payload, P.CharClientChargedbuffCmd, :all, 9, "the charged buff of the captured character (charged buffs)"},
    {:payload, P.MapLoginAck, :param, 4,
     "the parameter block (parameters); the rebuild sends stored HP and SP as maxima"},
    {:payload, P.CharOptionGetShortcutsizeAck, :all, 6,
     "the stored shortcut sizes of the captured character (options)"},
    {:payload, P.CharOptionGetWindowposAck, :all, 6, "the stored window positions of the captured character (options)"},
    {:payload, P.CharStatRemainpointCmd, :remain, 4, "the unspent stat points of the captured character (stat points)"},
    {:payload, P.CharChangeparamchangeCmd, [:params, :value], 4,
     "the parameter values (parameters); the rebuild sends stored HP and SP and 0 elsewhere"},
    {:payload, P.KqJoiningAlarmList, :all, 10, "the Kingdom Quests open to join (Kingdom Quest)"},
    {:payload, P.CharClientNewbieGuideViewListCmd, :all, 11, "the newbie guides the captured character has seen"},
    {:payload, P.CharClientCoininfoCmd, :exchangeable, 11,
     "the exchangeable coins of the captured character (coins); the placeholder sends the value of idle_in_world"},
    {:payload, P.CharMysteryvaultUiStateCmd, :state, 11,
     "the mystery vault window state of the captured character (mystery vault); the placeholder sends 0"},
    {:mobs,
     %{
       appear: [{P.BriefinfoRegenmobCmd, :handle, :mob_id}],
       lists: [{P.BriefinfoMobCmd, :mobs, :handle, :mob_id, 28}],
       gone: [{P.BriefinfoBriefinfodeleteCmd, :handle}],
       about: [{P.ActSomeonemovewalkCmd, :handle}, {P.ActSomeonemoverunCmd, :handle}, {P.ActSomeonestopCmd, :handle}],
       npc?: &__MODULE__.npc?/2
     }, 4, "the monsters of the map and their moves (mobs); the NPC elements of 0x1C09 are compared"}
  ]

  @scenario46_from "the address of the capture's client in the \"From\" notice; the rebuild sends the address of the test client. No milestone removes it"
  @scenario46_admin_race "order race of the original: &adminlevel sent right after 0x1803 is answered inside the 0x1803 burst; the rebuild answers after it (test/gm_command_test.exs). No milestone removes it"
  @prison_race "order race of the original: its 0x7C07 comes between 0x7005 and 0x700D; the rebuild answers in request order (test/map_entry_test.exs). No milestone removes it"
  @kq_race "order race of the original (its 0x581C comes after the WorldManager burst) and the Kingdom Quest list 0x581D (Kingdom Quest); the answer is checked by test/map_entry_test.exs"
  @inventory_race "order race of the original: 0x302C and 0x3020 sent before the end of the 0x1803 burst are answered inside it; the rebuild answers after it (test/map_entry_test.exs). No milestone removes it"
  @scenario46_target "0x2401 target select of the NPC click and its 0x2402 (combat)"
  @border "an NPC appear at the sight border (radius 1600): where the player stops at Storage Keeper Raina the rebuild's server position is 1593 and 1592 units from PostRoumenus, the client's stop point 1608 and 1613; the original handled each request up to 60 ms after its capture line, so its position was outside the radius and PostRoumenus appeared again at the next step (606, 847). 694 is a second appear of PostRemi 185 ms after the first, while the player runs along its border. The original's positions at its ticks are not in the capture. No milestone removes it"
  @z04_b2 "Z04-B2 fixed: the original answers the level refusal of a buy-back with the purchase answer 0x3004 {0x366B}, which the client ignores; the rebuild sends 0x305A {0x366B} (test/buy_back_test.exs compares it). No milestone removes it"

  # Scenario 46, one client: X46A (zone#1), played to the end. Sent and compared: &cleariv and the five &makeitem
  # of the setup (137 to 150), the stack onto a fuller and onto a full stack 0x300B (165, 174), the storage of
  # Raina (0x3C08 four times in page order, 185 to 188, 595 to 598, 832 to 835), the stack into storage cell 3
  # (190), the deposits 0x301C (196, 599) and the withdrawal 0x301E (839), the sales 0x3006 (273, 309, 351, 513)
  # with their buy-back entries 0x305C (handles 0 to 3, compared exactly), the buy-back 0x3059 onto an empty cell
  # (280), the purchase 0x3003 (316), the seven level refusals (357 to 370), the 46 &makeitem LeatherBoots (395 to
  # 512; the 46th finds no free cell and answers nothing), the buy-back with a full inventory 0x305A {0x366D} (525)
  # and the 36 HP soul stones 0x5001 (947). late_ms: 200 as in walk-run-portals (the tick-driven NPC appears of the
  # walks between Raina, James and Julia).
  defp scenario_46_deferrals(t) do
    @scenario46_entry ++
      [
        {:payload, [93], P.ActNoticeCmd, :all, 2, @scenario46_from},
        {:unsent, 48, [99], 2, @scenario46_admin_race},
        {:unsent, 42, [45], 2, @prison_race},
        {:unsent, 46, [107, 108, 109, 110], 10, @kq_race},
        {:unsent, 118, [121], 2, @inventory_race},
        {:unsent, 119, [120], 2, @inventory_race},
        {:absent, server(t, [0x242A, 0x1C18, 0x2429, 0x2428]), 4,
         "the abstates of the captured character (291 of the login protection, 728 and 729) and their resets (abstates)"},
        {:absent, server(t, [0x1035], [114]), 4,
         "the late and the once-a-minute 0x1035 (parameters, regeneration); the built one at 114 stays"},
        {:payload, [91], P.ChargedBoothslotsizeCmd, :size, 6,
         "the booth slot count of the new character X46A (booth size); the placeholder sends 5"},
        {:absent, [133], 9, "the 0x9010 at 67.3 s with the item change of the mushroom house (charged items)"},
        {:absent, [111, 134], 11,
         "the 0x3001 of the mushroom house 31000 in box 12: the original creates it at this first map login (111) and sets its end time at 67.3 s (134); the setup seeds the house (mini-house)"},
        {:absent, server(t, [0x5825, 0x581E]), 10,
         "the Kingdom Quest joining alarms and list updates on the WorldManager connection (Kingdom Quest)"},
        {:absent, server(t, [0x2079]), 11,
         "the script message E_Olympic of a map script, relayed by WorldManager (Z09-B72; scripts)"},
        {:unsent, 178, [181], 4, @scenario46_target},
        {:unsent, 263, [266], 4, @scenario46_target},
        {:unsent, 588, [591], 4, @scenario46_target},
        {:unsent, 715, [718], 4, @scenario46_target},
        {:unsent, 825, [828], 4, @scenario46_target},
        {:unsent, 937, [940], 4, @scenario46_target},
        {:absent, server(t, [0x243D]), 4, "0x243D cease fire after the target select of an NPC click (combat)"},
        {:absent, [224, 624, 866], 4,
         "0x1C0E of object 14204: no packet of the capture introduces this handle, it is not a player and not an NPC of the rebuild (objects)"},
        {:absent, [345], 4, "the chat line 0x2002 of a mob (handle 6430; mobs)"},
        {:absent, [267], 5,
         "Blacksmith James is a QuestNpc: the original opens the quest dialog 0x4401 (quests); the client answers it with the 0x201D at 269, which is sent"},
        {:extra, P.ActNpcmenuopenReq, 5,
         "Blacksmith James: the rebuild opens the NPC menu 0x201C {28} where the original sends the quest dialog 0x4401 (quests; issue 165); the 0x201C of Raina and Julia are compared"},
        {:absent, [318], 4, "the fame 0x106F after a purchase (fame); the rebuild has no fame"},
        {:absent, [319], 11, "the gamble coins 0xBC04 after a purchase (gamble); the rebuild has no coins"},
        {:absent, [358, 360, 362, 364, 366, 369, 371], 3, @z04_b2},
        {:extra, P.ItemRepurchaseAck, 3, @z04_b2},
        {:absent, [606, 694, 847], 2, @border}
      ]
  end

  test "26_11_16_46_items-merge-buyback-refusals" do
    :ok = Replay.Setups.items_merge_buyback_refusals()
    t = read("26_11_16_46_items-merge-buyback-refusals") |> Replay.Items.storage_pages_in_order()
    deferrals = scenario_46_deferrals(t)

    # no item packet is left out or replaced, and of the GM command lines only the &adminlevel of the order race
    Replay.assert_sent(t, @item_opcodes, deferrals: deferrals)
    assert Replay.unsent(t, [0x2001], deferrals: deferrals) == [48]

    Replay.assert_replay(t,
      stop: :end,
      endpoints: Replay.Topology.endpoints(),
      deferrals: deferrals,
      late_ms: 200
    )

    # the snapshot "after logout" of re-data/captures/26_11_16_46_items-merge-buyback-refusals-db.txt (item ID 0 is
    # LeatherBoots; lot NULL is written 1)
    admin = admin_id()
    boots = for slot <- [0 | Enum.to_list(3..47)], do: {9, slot, 0, 1}

    Replay.Items.assert_database(
      cen: [{11, 89_435}],
      storage_cen: [{admin, 0}],
      items: [
        {{:character, 11}, boots ++ [{9, 1, 3500, 50}, {9, 2, 250, 1}, {12, 0, 31_000, 1}]},
        {{:account, admin}, [{6, 0, 750, 1}, {6, 1, 3004, 1}, {6, 2, 3005, 1}, {6, 3, 3500, 20}]}
      ]
    )
  end

  # one :absent deferral per stand-in above
  @unbuilt [
    {:absent, U.CharFamechangeCmd, 4, "fame after &levelup (fame)"},
    {:absent, U.CharUseitemMinimonUseBroadCmd, 9, "the mini-mon broadcast of a player that enters (charged items)"},
    {:absent, U.BriefinfoAbstateChangeCmd, 4, "the abstates of the captured characters (abstates)"},
    {:absent, U.BriefinfoAbstateChangeListCmd, 4, "the abstate list of a player or mob in sight (abstates)"},
    {:absent, U.ActScriptMsgCmd, 10, "the script message of a running event on the WorldManager connection (events)"},
    {:absent, U.BatTargetinfoCmd, 4, "the target info of 0x2401 (combat)"},
    {:absent, U.BatExpgainCmd, 4, "the exp of a killed mob (combat)"},
    {:absent, U.BatLevelupCmd, 4, "the level-ups of &levelup 25 (level-up)"},
    {:absent, U.BatSumeonelevelupCmd, 4, "the level-ups of &levelup 25 as the other player sees them (level-up)"},
    {:absent, U.BatAbstatesetCmd, 4, "the abstate set of a player or mob in sight (abstates)"},
    {:absent, U.BatAbstateinformCmd, 4, "the title abstates and abstate 728 (abstates)"},
    {:absent, U.BatSkillbashCastSucAck, 4, "the skill cast at 784 s (combat)"},
    {:absent, U.BatCeaseFireCmd, 4, "cease fire after a target select or an NPC click (combat)"},
    {:absent, U.BatFamegainCmd, 4, "fame of &levelup 25 and of a kill (fame)"},
    {:absent, U.BatSwingStartCmd, 4, "the fights at 652 s to 790 s (combat)"},
    {:absent, U.BatSwingDamageCmd, 4, "the fights at 652 s to 790 s (combat)"},
    {:absent, U.BatSomeoneswingDamageCmd, 4, "the fights at 652 s to 790 s as the other player sees them (combat)"},
    {:absent, U.BatPkinpkfieldWmsCmd, 4, "the fights at 652 s to 790 s (combat)"},
    {:absent, U.BatSkillbashHitObjStartCmd, 4, "the skill cast at 784 s (combat)"},
    {:absent, U.BatSomeoneskillbashHitObjStartCmd, 4, "the skill cast at 784 s as the other player sees it (combat)"},
    {:absent, U.BatSkillbashHitDamageCmd, 4, "the skill cast at 784 s (combat)"},
    {:absent, U.BatSkillbashHitBlastCmd, 4, "the skill cast at 784 s (combat)"},
    {:absent, U.QuestScriptCmdReq, 5,
     "the quest dialog of Blacksmith James (quests); the rebuild answers the click with the NPC menu 0x201C (issue 167, point 13)"},
    {:absent, U.SkillEmpowpointCmd, 4, "the skill empower points of &levelup 25 (skills)"},
    {:absent, U.KqListAddAck, 10, "the Kingdom Quest list (Kingdom Quest)"},
    {:absent, U.KqListDeleteAck, 10, "the Kingdom Quest list updates (Kingdom Quest)"},
    {:absent, U.KqJoiningAlarmEndCmd, 10, "the end of a Kingdom Quest joining alarm (Kingdom Quest)"},
    {:absent, U.CtSetCmd, 6, "the titles gained in &levelup 25 (titles)"},
    {:absent, U.AnnounceW2cCmd, 4, "the announcement of level 20 after &levelup 25 (level-up)"},
    {:absent, U.GambleExchangecoinChangeCmd, 11, "the exchange coins of &levelup 25 (coins)"}
  ]

  # What every map entry of the item captures needs: the placeholders of later milestones in the entry bursts, the
  # monsters, abstates. The same entries as @deferrals and @in_world of test/replay/milestone2_test.exs and the
  # module-wide ones of its scenario 14.
  @scenario21_entry [
    {:payload, P.CharOptionImproveGetShortcutdataCmd, :all, 4,
     "the stored shortcut bar of the captured character (shortcuts); the placeholder sends an empty list"},
    {:payload, P.CharOptionImproveGetKeymapCmd, :all, 6,
     "the stored key map of the captured character (options); the placeholder sends an empty list"},
    {:payload, P.CharOptionImproveGetGameoptionCmd, :all, 6,
     "the stored game options of the captured character (options); the placeholder sends an empty list"},
    {:payload, P.CharClientBaseCmd, :fame, 4, "fame has no column yet; the rebuild sends 0"},
    {:payload, P.CharClientBaseCmd, :stat_distribute, 4, "stat distribution has no column yet; the rebuild sends 0"},
    {:payload, P.CharClientQuestReadCmd, :all, 5, "the read quests of the captured character (quests)"},
    {:payload, P.QuestResetTimeClientCmd, :all, 5, "the quest reset times (quests); the rebuild sends 0"},
    {:payload, P.CharClientSkillCmd, :all, 4, "the skills of the captured character (skills)"},
    {:payload, P.CharClientPassiveCmd, :all, 4, "the passive skills of the captured character (passives)"},
    {:payload, P.CharClientChartitleCmd, :all, 6, "the titles of the captured character (titles)"},
    {:payload, P.CharClientChargedbuffCmd, :all, 9, "the charged buff of the captured character (charged buffs)"},
    {:payload, P.MapLoginAck, :param, 4,
     "the parameter block (parameters); the rebuild sends stored HP and SP as maxima"},
    {:payload, P.CharOptionGetShortcutsizeAck, :all, 6,
     "the stored shortcut sizes of the captured character (options)"},
    {:payload, P.CharOptionGetWindowposAck, :all, 6, "the stored window positions of the captured character (options)"},
    {:mobs,
     %{
       appear: [{P.BriefinfoRegenmobCmd, :handle, :mob_id}],
       lists: [{P.BriefinfoMobCmd, :mobs, :handle, :mob_id, 28}],
       gone: [{P.BriefinfoBriefinfodeleteCmd, :handle}],
       about: [{P.ActSomeonemovewalkCmd, :handle}, {P.ActSomeonemoverunCmd, :handle}, {P.ActSomeonestopCmd, :handle}],
       npc?: &__MODULE__.npc?/2
     }, 4, "the monsters of the map and their moves (mobs); the NPC elements of 0x1C09 are compared"},
    {:absent, P.BatAbstateinformNoeffectCmd, 4, "the abstates 345 and 291 of the captured characters (abstates)"},
    {:absent, P.BatAbstateresetCmd, 4, "the reset of abstate 291 (abstates)"},
    {:payload, P.CharStatRemainpointCmd, :remain, 4, "the unspent stat points of the captured character (stat points)"},
    {:payload, P.CharChangeparamchangeCmd, [:params, :value], 4,
     "the parameter values (parameters); the rebuild sends stored HP and SP and 0 elsewhere"},
    {:payload, P.KqJoiningAlarmList, :all, 10, "the Kingdom Quests open to join (Kingdom Quest)"},
    {:payload, P.CharClientNewbieGuideViewListCmd, :all, 11, "the newbie guides the captured character has seen"},
    {:payload, P.CharClientCoininfoCmd, :exchangeable, 11,
     "the exchangeable coins of the captured characters (coins); the placeholder sends the value of idle_in_world"},
    {:payload, P.CharMysteryvaultUiStateCmd, :state, 11,
     "the mystery vault window state of the captured characters (mystery vault); the placeholder sends 0"},
    {:payload, P.BriefinfoLogincharacterCmd, :abstatebit, 4, "the abstate bits (abstates)"},
    {:payload, P.BriefinfoCharacterCmd, [:chars, :abstatebit], 4, "the abstate bits (abstates)"}
  ]

  @scenario21_from "the address of the capture's client in the \"From\" notice; the rebuild sends the address of the test client. No milestone removes it"
  @scenario21_box_12 "box 12 of 0x1047: the mini-house items (the mushroom house 31000) are not loaded; the rebuild sends no box 12, as the original for an empty box (mini-house)"
  @late_1035 "the late and the once-a-minute 0x1035, and the 0x1035 after a drop and an equip (parameters; issue 167); the built one of each map entry stays"

  # the "From <address>" notice of a GM's map entry, the 0x1047 of box 12, and every 0x1035 of a Zone connection but
  # its first (the one of the entry burst, which the rebuild sends)
  defp computed(transcript) do
    ps = transcript.packets
    from = for %{dir: :server, opcode: 0x2011, payload: <<_unused, _len, "From ", _::binary>>, index: i} <- ps, do: i
    box_12 = for %{dir: :server, opcode: 0x1047, payload: <<_count, 12, _::binary>>, index: i} <- ps, do: i

    late_1035 =
      ps
      |> Enum.filter(&(&1.dir == :server and &1.opcode == 0x1035 and String.starts_with?(&1.conn, "zone#")))
      |> Enum.group_by(& &1.conn, & &1.index)
      |> Enum.flat_map(fn {_conn, [_entry | late]} -> late end)
      |> Enum.sort()

    [
      {:payload, from, P.ActNoticeCmd, :all, 2, @scenario21_from},
      {:absent, box_12, 11, @scenario21_box_12},
      {:absent, late_1035, 4, @late_1035}
    ]
  end

  # the server packets of one connection with one of the opcodes, between two indices
  defp between(transcript, conn, range, opcodes) do
    for p <- transcript.packets, p.index in range, p.conn == conn, p.dir == :server, p.opcode in opcodes, do: p.index
  end

  @scenario21_prison_race "order race of the original: its 0x7C07 comes between 0x7005 and 0x700D; the rebuild answers in request order (test/map_entry_test.exs)"
  @scenario21_kq_race "order race of the original (its 0x581C comes after the WorldManager burst) and the Kingdom Quest list 0x581D (Kingdom Quest); the answer is checked by test/map_entry_test.exs"
  @scenario21_admin_race "order race of the original: &adminlevel sent right after 0x1803 is answered inside the 0x1803 burst; the rebuild answers after it (test/gm_command_test.exs)"
  @scenario21_inventory_race "order race of the original: 0x302C and 0x3020 sent before the end of the 0x1803 burst are answered inside it; the rebuild answers after it (test/map_entry_test.exs)"
  @scenario21_seeded "exception of ADR 0008, \"Starting state\" (issue 167, point 6): the setup seeds Test2 with level 33, HP 633 and SP 738, the outcome of &levelup 25 at 135 s and &fullpoint at 146 s; this field shows the state before them (level 8, HP 140, SP 165)"
  @combat "0x2401 target select, 0x2408, the attacks 0x242B, 0x2432 and the skill 0x2440 (combat); their answers are stand-ins above"
  @order "the HP change counter counts the HP changes of the fights (combat); the HP is compared"
  @ring "the random options of a SkullRing made by &makeitem (issue 167, point 10): the captured ring rolled one option, so its attribute is 3 bytes longer than the rebuild's, which rolls none; the whole packet is accepted"
  @ring_max "the random options of the two SkullRings raise max HP from 633 to 663 at the equips at 805 s and 810 s (parameters from equipment); the rebuild's max HP stays 633"
  @p02_b31 "P02-B31 fixed (issue 196): the click on the NPC with mob id 9361 at 1095 s (3504) does not replace the open Blacksmith James, so the buy-back of handle 5 at 3552 works (0x1033, 0x3001, 0x305D, 0x305A) where the original refuses all 19 with 0x3671; the later 18 are refused because the entry is gone. No milestone removes it"
  @spot "the ground spot is the dropper's server position at the confirmation, or a random point of the next ring when it is taken (the boots at 4304): the original's mover stood up to 4 units from the rebuild's (tick phase, handling delay, as for 0x3C01 in Replay.Masks); test/drop_test.exs compares the spot at a set position"
  @handling "the server position of a mover at the instant of a request: the original handled the packet up to 45 ms after its capture line (the relay's own delay bounds it), one unit at run speed is 8 ms; test/movement_test.exs compares these fields with capture 45 at a set clock"
  @scenario21_border "the sight border of an NPC (1600 units): the original's server position of a runner differs from the rebuild's by its tick phase and handling delay, so a run along the border crosses it at other instants. No milestone removes it"

  @scenario_21_deferrals [
    # -- the entries: order races of the original, as in the milestone 2 tests
    {:unsent, 49, [52], 2, @scenario21_prison_race},
    {:unsent, 188, [191], 2, @scenario21_prison_race},
    {:unsent, 53, [118, 119, 120, 121], 10, @scenario21_kq_race},
    {:unsent, 199, [207, 208, 209, 210], 10, @scenario21_kq_race},
    {:unsent, 55, [108], 2, @scenario21_admin_race},
    {:unsent, 205, [266], 2, @scenario21_inventory_race},
    {:unsent, 206, [274], 2, @scenario21_inventory_race},
    {:absent, [264], 4,
     "the 0x2013 {B} the original sends to the players in sight inside 0x1803, between the abstate packets of the login protection; its cause is not reconstructed"},
    {:payload, [245, 247], P.BriefinfoMobCmd, :all, 4,
     "the list borders of B's entry: the original sends a full list of 28 (27 NPCs and one monster), the player list, then the rest (two NPCs and five monsters); the rebuild's lists hold no monsters, so its first list holds 28 NPCs and its second one (mobs). The two lists are not consecutive, so the :mobs deferral cannot join them"},
    # -- the seeded outcome of &levelup 25 and &fullpoint
    {:payload, [19], P.UserLoginworldAck, [:avatars, :level], 4, @scenario21_seeded},
    {:payload, [29], P.CharClientBaseCmd, :level, 4, @scenario21_seeded},
    {:payload, [29], P.CharClientBaseCmd, :hp, 4, @scenario21_seeded},
    {:payload, [29], P.CharClientBaseCmd, :sp, 4, @scenario21_seeded},
    {:payload, [125], P.BatHpchangeCmd, :hp, 4, @scenario21_seeded},
    {:payload, [126], P.BatSpchangeCmd, :sp, 4, @scenario21_seeded},
    {:payload, [246], P.BriefinfoCharacterCmd, [:chars, :level], 4, @scenario21_seeded},
    {:unsent, 543, [], 4, "&fullpoint (stat points); the setup seeds its outcome (issue 167, point 6)"},
    # -- &getmoney
    {:absent, [537], 3,
     "Z11-B32 fixed (issue 186): the original sends 0x300A after the 0x1033 of &getmoney, the rebuild does not. No milestone removes it"},
    # -- the rings
    {:payload, [600, 604, 4367, 4373], P.ItemCellchangeCmd, :all, 4, @ring},
    {:payload, [2843, 2854], P.ItemEquipchangeCmd, :all, 4, @ring},
    # -- mobs and combat
    {:absent, [1305, 1306, 1362, 1363, 2608, 2610, 2747, 2750], 4, "the chat lines 0x2002 of the mobs (mobs)"},
    {:absent, [1521, 1522, 2818, 2819], 4, "0x1805 of the killed mobs (handles 5380 and 6678) (combat)"},
    {:absent, [1876, 2620, 2695], 4,
     "0x240E after the hits of a mob at 731 s and 780 s and 0x240F after the skill at 784 s (combat)"},
    {:absent, [3109], 4,
     "0x1C0E of handle 14204, an object never shown on this connection (no mob or NPC of the map; mobs)"},
    # -- HP for the potions
    {:instead, 1578, [], %P.ActChatReq{item_link_count: 0, content: "&sethp 632", links: ""}, 4,
     "&staticdamage 1 (combat): it lets a mob take 1 HP at 731 s before the potion at 746 s; &sethp 632 sets that HP (issue 167, point 11)"},
    {:instead, 2735, [], %P.ActChatReq{item_link_count: 0, content: "&sethp 632", links: ""}, 4,
     "&staticdamage without an argument (combat), replaced by &sethp 632: a mob took 1 HP at 780 s (2620), before the potion at 790 s (2775)"},
    {:instead, 3211, [], %P.ActChatReq{item_link_count: 0, content: "&sethp 632", links: ""}, 4,
     "0x2401 target select (combat), replaced by &sethp 632: the potion at 1001 s (3358) heals in the original because the ring options raised max HP to 663; with the rebuild's max HP of 633 the use would be refused (0x3016) and every later lot would differ"},
    {:payload, [2323, 2778, 3362, 3910, 3935], P.BatHpchangeCmd, :order, 4, @order},
    {:payload, [3362], P.BatHpchangeCmd, :hp, 4, @ring_max},
    # -- sight
    {:extra, P.BriefinfoRegenmobCmd, 2,
     "B's run at 208 s (681 to 687) leaves the sight of NPC 88 by 1 to 18 units by the client's own positions and comes back; the rebuild sends its appear again, the original's server position did not cross. " <>
       @scenario21_border},
    {:absent, [3204], 2,
     "the original shows NPC 29 a second time at 915.1 s, with the player 1600 units away by its own positions and running off; the rebuild's position did not come back inside. " <>
       @scenario21_border},
    {:payload, [3087], P.BriefinfoLogincharacterCmd, :dir, 2,
     "B's direction after its last move of 6 units at 521 s: the direction of so short a move depends on the server position it starts from (tick phase, handling delay). No milestone removes it"},
    {:payload, [3090], P.BriefinfoLogincharacterCmd, :x, 2,
     "A's position at the tick that brings it into B's sight: the original's tick phase and handling delays are not in the capture. No milestone removes it"},
    {:payload, [3090], P.BriefinfoLogincharacterCmd, :y, 2,
     "A's position at the tick that brings it into B's sight: the original's tick phase and handling delays are not in the capture. No milestone removes it"},
    # -- storage
    {:payload, [3017, 3018, 3019, 3020], P.MenuOpenstorageCmd, :all, 3,
     "the four 0x3C08 of the storage: the capture has pages 1, 2, 3, 0 (the order of the database answers), the rebuild sends 0, 1, 2, 3 (issue 203); test/storage_test.exs compares the four pages of capture 46. No milestone removes it"},
    # -- Blacksmith James
    {:extra, P.ActNpcmenuopenReq, 5,
     "the NPC menu 0x201C the rebuild sends for the click on Blacksmith James where the capture has the quest dialog 0x4401 (quests; issue 167, point 13); the client's 0x201D {1} is sent as captured and the shop 0x3C09 is compared"},
    # -- P02-B31
    {:extra, P.CharCenchangeCmd, 3, @p02_b31},
    {:extra, P.ItemCellchangeCmd, 3, @p02_b31},
    {:extra, P.ItemSellItemDeleteCmd, 3, @p02_b31},
    {:payload, [3841, 3865], P.CharCenchangeCmd, :cen, 3,
     "the cen after the soul stone purchases: 18 less than captured, the price of the three potions bought back at 3552. " <>
       @p02_b31},
    # -- the pick-up at 1506 s
    {:absent, [4396], 3,
     "order race of the original: at this pick-up its 0x1805 comes before 0x300A, at the three others (1116, 1216, 4391) after it, as in the rebuild; the rebuild's 0x1805 is dropped by the :extra entry. No milestone removes it"},
    {:extra, P.MapLogoutCmd, 3,
     "the 0x1805 of the pick-up at 4392, which the rebuild sends behind 0x300A where the capture has it before (order race of the original at 4396). No milestone removes it"}
  ]

  @scenario_21_masks [
    {P.BriefinfoDropeditemCmd, :x, @spot},
    {P.BriefinfoDropeditemCmd, :y, @spot},
    {P.ActSomeonemovewalkCmd, :from_x, @handling},
    {P.ActSomeonemovewalkCmd, :from_y, @handling},
    {P.ActSomeonemoverunCmd, :from_x, @handling},
    {P.ActSomeonemoverunCmd, :from_y, @handling},
    {P.ActSomeonestopCmd, :x, @handling},
    {P.ActSomeonestopCmd, :y, @handling}
  ]

  # zone#1 is A (Test2, admin level 100), zone#2 is B (X14B). Played to the end: both entries, A's GM setup (&cleariv,
  # &getmoney, &makeitem; &levelup and &fullpoint are seeded), split and merge, the uses at full HP, drop and pick-up
  # of a stack, the boots A drops and B picks up when the right ends, the destroy, the potions (HP set by &sethp in
  # place of &staticdamage), the rings, the storage (item in and out, cen in and out), sell and buy-back at Blacksmith
  # James, the soul stones (purchase, &sethp 1, &setsp 1, use), the KQ pick-up limit, the full inventory (50
  # &makeitem, the refused unequip and pick-up) and the last pick-ups. late_ms: 200 as in walk-run-portals.
  test "26_11_15_21_items-drop-split-storage-use-shop" do
    transcript = read("26_11_15_21_items-drop-split-storage-use-shop")

    fights =
      for %{dir: :client, opcode: op, index: i} <- transcript.packets,
          op in [0x2401, 0x2408, 0x242B, 0x2432, 0x2440],
          i != 3211,
          do: {:unsent, i, [], 4, @combat}

    level_up =
      {:unsent, 345, between(transcript, "zone#1", 346..528, [0x105B, 0x240E, 0x240F]), 4,
       "&levelup 25 (level-up) with its 25 0x105B and the 0x240E and 0x240F at its end; the setup seeds its outcome (issue 167, point 6)"}

    refused = for %{dir: :server, opcode: 0x305A, payload: <<0x71, 0x36>>, index: i} <- transcript.packets, do: i
    assert length(refused) == 19

    deferrals =
      @scenario21_entry ++
        @unbuilt ++
        computed(transcript) ++
        @scenario_21_deferrals ++
        fights ++ [level_up, {:payload, refused, P.ItemRepurchaseAck, :error, 3, @p02_b31}]

    Replay.assert_sent(transcript, @item_opcodes, deferrals: deferrals)
    :ok = Replay.Setups.items_drop_split_storage_use_shop()

    Replay.assert_replay(transcript,
      stop: :end,
      endpoints: Replay.Topology.endpoints(),
      deferrals: deferrals,
      masks: @scenario_21_masks,
      late_ms: 200
    )
  end

  # the stand-ins that scenario 21c needs, one :absent deferral each
  @scenario21c_unbuilt [
    {:absent, U.BriefinfoAbstateChangeCmd, 4,
     "the abstates 345, 291 (the login protection), 422, 424, 425, 427 and 728 of Test1235 in its own brief (abstates)"},
    {:absent, U.BatAbstateinformCmd, 4,
     "the abstates 422, 424, 425 and 427 without end and 728 of Test1235 (abstates)"},
    {:absent, U.KqListAddAck, 10, "the Kingdom Quest list 0x581D behind the 0x581C (Kingdom Quest)"},
    {:absent, U.KqListDeleteAck, 10, "the Kingdom Quest list update 0x581E at 31 s (Kingdom Quest)"},
    {:absent, U.KqJoiningAlarmEndCmd, 10,
     "the ends of five Kingdom Quest joining alarms 0x5825 at 31 s (Kingdom Quest)"}
  ]

  # Scenario 21c, one client: Test1235 (zone#1, admin level 100) with the Leather Boots at inventory cell 27 whose end
  # time (2020-01-01 00:00) has passed (capture-validation §21.2). Played to the end: the login, the map entry (the
  # boots stay in the entry burst), a short walk, and the expiry 0x3001 {0x241B, 0x241B, 0xFFFF} (183), the last
  # packet of zone#1. The setup is the login burst alone (issue 167, point 5).
  #
  # The expiry phase (issue 167, point 15): the original checks at the WorldManager's minute change, at 66.104 s, 54.9 s
  # after the 0x1803 (49); the rebuild checks 60 s after the 0x1803 of the connection, at 71.17 s, behind the
  # transcript's end (66.169 s). The offset of -5 100 ms puts the rebuild's first check at 66.07 s. Only the order is
  # compared: every offset that puts the check behind the last compared line of zone#1 and before 183 passes; the
  # expiry time is not asserted.
  test "26_11_15_21c_expired-item" do
    :ok = Replay.Setups.expired_item()
    t = read("26_11_15_21c_expired-item")

    deferrals =
      @scenario21_entry ++
        @scenario21c_unbuilt ++
        computed(t) ++
        admin_levels(t) ++
        [{:unsent, 54, [119], 2, @scenario21_inventory_race}]

    # no item packet is left out or replaced, and of the GM command lines only the &adminlevel of the order race
    Replay.assert_sent(t, @item_opcodes, deferrals: deferrals)
    assert Replay.unsent(t, [0x2001], deferrals: deferrals) == [50]

    Replay.assert_replay(t,
      stop: :end,
      endpoints: Replay.Topology.endpoints(),
      deferrals: deferrals,
      timer_offsets: %{{:timer, :expiry} => -5_100}
    )

    # the boots are deleted (the original's 0x3459 DESTROY_REQ of their key, §21.2); the 30 other instances of the
    # burst stay
    kept =
      for s <- Replay.Items.from_burst(t, "zone#1", {:character, 2}),
          {s.box, s.slot} != {9, 27},
          do: {s.box, s.slot, s.item_id, s.lot}

    assert length(kept) == 30
    Replay.Items.assert_database(items: [{{:character, 2}, kept}])
  end

  # one :absent deferral per stand-in that scenario 53 needs
  @scenario53_unbuilt [
    {:absent, U.CharUseitemMinimonUseBroadCmd, 9, "the mini-mon broadcast of a player that enters (charged items)"},
    {:absent, U.BriefinfoAbstateChangeCmd, 4, "the abstate 291 of the login protection (abstates)"},
    {:absent, U.BriefinfoAbstateChangeListCmd, 4, "the abstate list of a player in sight (abstates)"},
    {:absent, U.BatAbstatesetCmd, 4, "the abstate set of a player in sight (abstates)"},
    {:absent, U.ActScriptMsgCmd, 11,
     "the script message E_Olympic of a map script, relayed by WorldManager (Z09-B72; scripts)"},
    {:absent, U.BatTargetinfoCmd, 4,
     "0x2402 target info, the answer to the target select 0x2401 (combat); the 0x2401 and 0x2408 are sent as captured and the rebuild drops them"},
    {:absent, U.BatCeaseFireCmd, 4, "0x243D cease fire after a target select or an NPC click (combat)"},
    {:absent, U.QuestScriptCmdReq, 5,
     "the quest dialog 0x4401 the original opens at Storage Keeper Raina (134, 289) and Blacksmith James (453) (quests); the client's 0x201D {1} is sent as captured"},
    {:absent, U.KqListAddAck, 10, "the Kingdom Quest list 0x581D (Kingdom Quest)"}
  ]

  @scenario53_from "the address of the capture's client in the \"From\" notice; the rebuild sends the address of the test client. No milestone removes it"
  @scenario53_box_12 "box 12 of 0x1047: the mini-house items (the mushroom house 31000) are not loaded; the rebuild sends no box 12, as the original for an empty box (mini-house). B's first burst (zone#2) has none: the original creates the house behind it, the setup seeds it (issue 167, point 6)"
  @scenario53_1035 "the late and the once-a-minute 0x1035, and the 0x1035 after a drop, an equip and an unequip (parameters; issue 167); the built one behind each 0x1803 stays"
  @scenario53_kq_race "order race of the original (its 0x581C comes after the WorldManager burst); the answer is checked by test/map_entry_test.exs"
  @scenario53_kq_again "a later 0x581B of the session (one per &linkto), answered by nothing: with the first one left out (the order race) the rebuild would answer this one with 0x581C; only the first of a session is answered (test/map_entry_test.exs)"
  @scenario53_inventory_race "order race of the original: 0x302C and 0x3020 sent before the end of the 0x1803 burst are answered inside it; the rebuild answers after it (test/map_entry_test.exs). No milestone removes it"
  @scenario53_order "the HP change counter of 0x240E is the rebuild's own until combat (Zone.SoulStone): the original counts on across a &linkto on one connection (2, 3, up to 10 on zone#6), the rebuild sends 1 in every entry burst (Zone.Player.reset/2)"
  @scenario53_lists "the list borders of an entry with a player in sight: the original sends a full list of 28 (NPCs and monsters), the player list 0x1C07, then the rest; the rebuild's lists hold no monsters, so its first list holds 28 NPCs. The two lists are not consecutive, so the :mobs deferral cannot join them"
  @scenario53_entry_stop "the 0x2013 the original sends to the players in sight inside the 0x1803 of an arriving player, between the abstate packets of the login protection and 0x112C; its cause is not reconstructed"
  @scenario53_monsters "the moves and deletes of the monsters of the map (mobs): between &dimension 1 (3722) and &dimension 0 (4561) the original deletes and shows them again on every step (P02-B27), so the :mobs deferral alone loses track of them"

  # the first server packet with `opcode` behind the client packet `c` on its connection
  defp answer(t, c, opcode) do
    Enum.find(t.packets, &(&1.index > c.index and &1.conn == c.conn and &1.dir == :server and &1.opcode == opcode))
  end

  # What the transcript itself gives, part 1: the "From" notices, box 12, the two NPC lists around a player list and
  # the 0x2013 inside an entry burst.
  defp scenario_53_bursts(t) do
    from =
      for %{dir: :server, opcode: 0x2011, payload: <<_unused, _len, "From ", _::binary>>, index: i} <- t.packets, do: i

    box_12 = for %{dir: :server, opcode: 0x1047, payload: <<_count, 12, _::binary>>, index: i} <- t.packets, do: i

    [
      {:payload, from, P.ActNoticeCmd, :all, 2, @scenario53_from},
      {:absent, box_12, 11, @scenario53_box_12},
      {:payload, around(t, [0x1C09, 0x1C07, 0x1C09], [0, 2]), P.BriefinfoMobCmd, :all, 4, @scenario53_lists},
      {:absent, around(t, [0x1C18, 0x2013, 0x112C], [1]), 4, @scenario53_entry_stop}
    ]
  end

  # Part 2, per 0x1803 (a login or a &linkto): every 0x1035 of a Zone connection but the first behind each 0x1803, and
  # the 0x240E of every entry burst but the first of its connection.
  defp scenario_53_entries(t) do
    entries = for %{dir: :client, opcode: 0x1803} = c <- t.packets, do: c
    built = MapSet.new(entries, &answer(t, &1, 0x1035).index)
    late = for %{dir: :server, opcode: 0x1035, conn: "zone#" <> _, index: i} <- t.packets, i not in built, do: i

    orders =
      entries
      |> Enum.group_by(& &1.conn)
      |> Enum.flat_map(fn {_conn, [_first | later]} -> Enum.map(later, &answer(t, &1, 0x240E).index) end)
      |> Enum.sort()

    [{:absent, late, 4, @scenario53_1035}, {:payload, orders, P.BatHpchangeCmd, :order, 4, @scenario53_order}]
  end

  # Part 3, the order races: 0x302C and 0x3020 with their answers 0x302D and 0x3021, the first 0x581B of each
  # WorldManager connection with its 0x581C, and the later 0x581B.
  defp scenario_53_races(t) do
    inventory =
      for %{dir: :client, opcode: op} = c <- t.packets, op in [0x302C, 0x3020] do
        {:unsent, c.index, [answer(t, c, op + 1).index], 2, @scenario53_inventory_race}
      end

    kq =
      t.packets
      |> Enum.filter(&match?(%{dir: :client, opcode: 0x581B}, &1))
      |> Enum.group_by(& &1.conn)
      |> Enum.flat_map(fn {_conn, [first | later]} ->
        [{:unsent, first.index, [answer(t, first, 0x581C).index], 10, @scenario53_kq_race}] ++
          for(c <- later, do: {:unsent, c.index, [], 10, @scenario53_kq_again})
      end)

    inventory ++ kq
  end

  # Part 4: the moves, stops and deletes of every handle that a 0x1C08 shows as a monster.
  defp scenario_53_monsters(t) do
    monsters =
      for %{dir: :server, opcode: 0x1C08, payload: <<h::little-16, _mode, mob_id::little-16, _::binary>>} <- t.packets,
          not npc?("RouN", mob_id),
          into: MapSet.new(),
          do: h

    packets =
      for %{dir: :server, opcode: op, payload: <<h::little-16, _::binary>>, index: i} <- t.packets,
          op in [0x2018, 0x201A, 0x2013, 0x1C0E],
          h in monsters,
          do: i

    [{:absent, packets, 4, @scenario53_monsters}]
  end

  # the indices at the positions `take` of every run of consecutive server packets of one Zone connection with the
  # opcodes `run`
  defp around(t, run, take) do
    t.packets
    |> Enum.filter(&(&1.dir == :server and String.starts_with?(&1.conn, "zone#")))
    |> Enum.group_by(& &1.conn)
    |> Enum.flat_map(fn {_conn, ps} ->
      ps
      |> Enum.chunk_every(length(run), 1, :discard)
      |> Enum.filter(&(Enum.map(&1, fn p -> p.opcode end) == run))
      |> Enum.flat_map(fn chunk -> Enum.map(take, &Enum.at(chunk, &1).index) end)
    end)
    |> Enum.sort()
  end

  @kick "issue 167, point 12: &linkto onto blocked ground with no free cell in reach. The original kicks B with 0x0C17 {0x685} and keeps the old position; the rebuild puts the player on the regen point (docs/technical/flows/map-change.md). The line is unsent, the 0x0C17 absent, and the Zone connection is closed by close_after at its last played packet; of the original's two 0x1805 to A that close causes the first. No milestone removes it"
  @kick_unseen "issue 167, point 12, as the other four kicks; B stood at 8000 / 7050, 2049 units from A, so the close sends A no 0x1805 and both of the original's are left out. No milestone removes it"
  @link_unseen "the original sends A the 0x1805 of B's &linkto although A was not shown B at that time (B 1684 to 3000 units from A at 7238 / 8952, sight 1600; no 0x1C06 since the last 0x1805); the rebuild sends it only to the players that see B (docs/technical/sight.md). No decision covers it"
  @scenario53_border "an NPC appear at the sight border (1600 units): the original's server position of a runner differs from the rebuild's by its tick phase and handling delay. 155: the NPC 9361 (5645 / 8924) was in sight since the entry and A's run ends 1599.8 units from it by the client's own points; the original sends its appear again. 541: a second appear of the NPC 5605, 46 ms after the first (540), while A runs along its border. No milestone removes it"
  @kq_place "the map and position of X53B in the character list (sKQMapName, nKQCoord): the original writes them at every logout (empty after the prep, RouN 6921 / 8657 after the first session); the rebuild keeps the stored value (Kingdom Quest)"
  @stop_position "the server position of a player at its last stop: the original handled the stop up to 45 ms after its capture line, so the position differs by 1 to 5 units (A stands at 7238 / 8952 from 567 s on, the rebuild has 7233 / 8950); test/movement_test.exs compares these fields with capture 45 at a set clock. No milestone removes it"
  @saved_position "the position the session before saved, B's server position at its last stop: 1 to 2 units from the original's (handling delay, as @stop_position). No milestone removes it"
  @scenario53_tick "B's position at the tick that brings it into A's sight (5840 / 8172 captured, 5836 / 8161 rebuilt): the original's tick phase and handling delays are not in the capture. No milestone removes it"
  @link_dir "the direction of a player after a &linkto inside the map: the original shows 90, as after a login (A at 4929, B at 5117 and 5299, whose directions before were other ones); the rebuild keeps the direction (Zone.Player.reset/2). No decision covers it"
  @short_move_dir "B's direction after its last move (88 captured, 89 rebuilt): the direction of a short move depends on the server position it starts from (tick phase, handling delay). No milestone removes it"
  @equip_brief "A's brief in B's entry list after the equips at 2022.9 s and 2023.8 s: the original shows direction 90 and emote frame 0, the values of a new player, although A ran last with direction 4 (the list at 5101) and did not move since; the rebuild sends A's direction and the cleared emote frame 0xFFFF. Not in the bug register, no decision covers it yet: issue 256 finds the cause and removes this entry or cites its decision here"
  @z18_b16 "Z18-B16 fixed (issue 173): the pick-up bit of 0x1C0B is the one of the entering player (0), the original sends the stored bit computed for the dropper (8). B's three 0x3009 (3113, 3116, 3127) are sent as captured and their 0x300A {0x345} compared. No milestone removes it"
  @scenario53_spot "the ground spot is the dropper's server position at the confirmation: the original's mover stood up to 5 units from the rebuild's (tick phase, handling delay, as for 0x3C01 in Replay.Masks); test/drop_test.exs compares the spot at a set position"
  @scenario53_handling "the server position of a mover at the instant of a request: the original handled the packet up to 45 ms after its capture line (the relay's own delay bounds it); test/movement_test.exs compares these fields with capture 45 at a set clock"
  @scenario53_dimension "the exchange of a dimension change (issue 154): at &dimension 1 (3722) and &dimension 0 (4561) the GM B gets the delete or the appear of every object whose sight changes, and A, who sees B again, its appear with the move sent behind it; the original sends none at the command (P02-B27) and shows B to A only at B's next move (4605, which is compared). No milestone removes it"
  @p02_b27 "P02-B27 fixed for ground items (issues 169 and 191; capture-validation §31.5), the three expected differences: B gets 0x1805 {10505} at &dimension 1 (1781.747, added after 3722), no 0x1C0A at the 20 s re-broadcast (1796.889, index 4560 absent; B's connection must be quiet before 4561) and 0x1C0A {10505} at &dimension 0 (1797.524, added after 4561, the payload of 4560). test/drop_test.exs checks the exchange (\"the dimension exchange\"). No milestone removes it"
  @scenario53_mob_inform "0x1C01 for a monster the client was shown in the P02-B27 storm and its 0x1C08 answer (mobs)"

  @scenario_53_deferrals [
    # -- the quest dialogs of Raina and James
    {:extra, P.ActNpcmenuopenReq, 5,
     "the NPC menu 0x201C the rebuild sends for the clicks on Storage Keeper Raina (131, 287) and Blacksmith James (450) where the capture has the quest dialog 0x4401 (quests; issue 167, point 13); the client's 0x201D {1} is sent as captured and the storage pages and the shop are compared. The 0x201C of Healer Julia (589) is compared"},
    # -- sight
    {:absent, [155, 541], 2, @scenario53_border},
    {:absent, [412, 1034, 4966, 5154, 5338], 4,
     "0x1C0E of object 14204: no packet of the capture introduces this handle, it is not a player and not an NPC of the rebuild (objects)"},
    # -- &getmoney
    {:absent, [515], 3,
     "Z11-B32 fixed (issue 186): the original sends 0x300A after the 0x1033 of &getmoney, the rebuild does not. No milestone removes it"},
    # -- B's first map login
    {:payload, [994], P.ChargedBoothslotsizeCmd, :size, 6,
     "the booth slot count of the new character X53B (booth size); the placeholder sends 5"},
    {:absent, [1048], 9, "the 0x9010 at 993.7 s with the item change of the mushroom house (charged items)"},
    {:absent, [1016, 1049], 11,
     "the 0x3001 of the mushroom house 31000 in box 12: the original creates it at B's first map login (1016) and sets its end time at 993.7 s (1049); the setup seeds the house (mini-house; issue 167, point 6)"},
    # -- the five kicks
    {:unsent, 1156, [1157, 1159], 2, @kick},
    {:unsent, 1326, [1327, 1329], 2, @kick},
    {:unsent, 1546, [1547, 1549], 2, @kick},
    {:unsent, 1853, [1854, 1855, 1856], 2, @kick_unseen},
    {:unsent, 2739, [2740, 2742], 2, @kick},
    {:payload, [1189, 1352, 1572, 1884, 2779], P.UserLoginworldAck, [:avatars, :kq_map_name], 10, @kq_place},
    {:payload, [1189, 1352, 1572, 1884, 2779], P.UserLoginworldAck, [:avatars, :kq_x], 10, @kq_place},
    {:payload, [1189, 1352, 1572, 1884, 2779], P.UserLoginworldAck, [:avatars, :kq_y], 10, @kq_place},
    {:payload, [1582], P.CharClientBaseCmd, :x, 2, @saved_position},
    {:payload, [1199, 1362, 1582], P.CharClientBaseCmd, :y, 2, @saved_position},
    {:payload, [1598], P.MapLoginAck, :x, 2, @saved_position},
    {:payload, [1215, 1378, 1598], P.MapLoginAck, :y, 2, @saved_position},
    {:payload, [1673], P.BriefinfoLogincharacterCmd, :x, 2, @saved_position},
    {:payload, [1301, 1456, 1673], P.BriefinfoLogincharacterCmd, :y, 2, @saved_position},
    # -- &linkto
    {:absent, [1787, 2011, 2078, 2147, 2213, 2281, 3007], 2, @link_unseen},
    {:payload, [4929, 5117, 5299], P.BriefinfoLogincharacterCmd, :dir, 2, @link_dir},
    # -- positions of standing players
    {:payload, [1053], P.BriefinfoLogincharacterCmd, :x, 2, @stop_position},
    {:payload, [1053, 4605], P.BriefinfoLogincharacterCmd, :y, 2, @stop_position},
    {:payload, [1055], P.BriefinfoLogincharacterCmd, :x, 2, @scenario53_tick},
    {:payload, [1055], P.BriefinfoLogincharacterCmd, :y, 2, @scenario53_tick},
    {:payload, [1276, 1428, 1657, 2322, 2438, 2526, 2601, 2683, 2872, 3048, 4914], P.BriefinfoCharacterCmd,
     [:chars, :x], 2, @stop_position},
    {:payload, [1276, 1428, 1657, 2322, 2438, 2526, 2601, 2683, 2872, 3048, 4914, 5101, 5283], P.BriefinfoCharacterCmd,
     [:chars, :y], 2, @stop_position},
    {:payload, [4914], P.BriefinfoCharacterCmd, [:chars, :dir], 2, @short_move_dir},
    {:payload, [5283], P.BriefinfoCharacterCmd, [:chars, :dir], 3, @equip_brief},
    {:payload, [5283], P.BriefinfoCharacterCmd, [:chars, :emoticon_frame], 3, @equip_brief},
    # -- the ground item of B's entry
    {:payload, [3050], P.BriefinfoItemonfieldCmd, [:items, :attr], 3, @z18_b16},
    {:payload, [3050], P.BriefinfoItemonfieldCmd, [:items, :x], 3, @scenario53_spot},
    {:payload, [3050], P.BriefinfoItemonfieldCmd, [:items, :y], 3, @scenario53_spot},
    # -- &dimension
    {:extra, P.BriefinfoBriefinfodeleteCmd, 2, @scenario53_dimension},
    {:extra, P.BriefinfoLogincharacterCmd, 2, @scenario53_dimension},
    {:extra, P.BriefinfoRegenmobCmd, 2, @scenario53_dimension},
    {:extra, P.ActSomeonemoverunCmd, 2, @scenario53_dimension},
    {:added, 3722, %P.MapLogoutCmd{handle: 10_505}, 3, @p02_b27},
    {:absent, [4560], 3, @p02_b27},
    {:added, 4561,
     %P.BriefinfoDropeditemCmd{handle: 10_505, item_id: 0, x: 7176, y: 8854, drop_mob_handle: 8013, attr: 8}, 3,
     @p02_b27},
    {:unsent, 4564, [], 4, @scenario53_mob_inform},
    {:unsent, 4575, [], 4, @scenario53_mob_inform}
  ]

  @scenario_53_masks [
    {P.BriefinfoDropeditemCmd, :x, @scenario53_spot},
    {P.BriefinfoDropeditemCmd, :y, @scenario53_spot},
    {P.ActSomeonemovewalkCmd, :from_x, @scenario53_handling},
    {P.ActSomeonemovewalkCmd, :from_y, @scenario53_handling},
    {P.ActSomeonemoverunCmd, :from_x, @scenario53_handling},
    {P.ActSomeonemoverunCmd, :from_y, @scenario53_handling},
    {P.ActSomeonestopCmd, :x, @scenario53_handling},
    {P.ActSomeonestopCmd, :y, @scenario53_handling}
  ]

  # Scenarios 53 and 55, two clients, played to the end. zone#1 is A (X53A, admin level 100); zone#2 to zone#7 are
  # the six logins of B (X53B, admin level 100).
  test "26_12_04_53_items-bound-storage-arrange-equip-briefs" do
    :ok = Replay.Setups.items_bound_storage_arrange_equip_briefs()
    t = read("26_12_04_53_items-bound-storage-arrange-equip-briefs") |> Replay.Items.storage_pages_in_order()
    admin_levels = admin_levels(t)

    deferrals =
      @scenario21_entry ++
        @scenario53_unbuilt ++
        scenario_53_bursts(t) ++
        scenario_53_entries(t) ++
        scenario_53_races(t) ++
        scenario_53_monsters(t) ++
        admin_levels ++
        @scenario_53_deferrals ++
        [
          {:absent, server(t, [0x581F, 0x5824]), 10, "the Kingdom Quest notices 0x581F and 0x5824 (Kingdom Quest)"},
          {:absent, server(t, [0x0845]), 6,
           "0x0845, the spam filter row of the account admin after each map login of A (issue 167, point 12; chat options)"},
          {:absent, server(t, [0x2002]), 4, "the chat lines 0x2002 of the mobs (mobs)"}
        ]

    # no item packet is left out or replaced; of the GM command lines only the &adminlevel of the order race and the
    # five &linkto onto blocked ground
    Replay.assert_sent(t, @item_opcodes, deferrals: deferrals)
    order_race = for {:unsent, i, _answers, _m, _r} <- admin_levels, do: i
    assert Replay.unsent(t, [0x2001], deferrals: deferrals) == Enum.sort(order_race ++ [1156, 1326, 1546, 1853, 2739])

    ring = fn -> Replay.Topology.all(Application, :put_env, [:pinata, :random_source, TestRandomRing]) end
    rand = fn -> Replay.Topology.all(Application, :delete_env, [:pinata, :random_source]) end
    on_exit(rand)

    Replay.assert_replay(t,
      stop: :end,
      endpoints: Replay.Topology.endpoints(),
      deferrals: deferrals,
      masks: @scenario_53_masks,
      close_after: [1147, 1321, 1530, 1846, 2708],
      before: %{2483 => ring, 2487 => rand, 2912 => ring, 2916 => rand},
      late_ms: 200
    )

    # the snapshot "after logout" of re-data/captures/26_12_04_53_items-bound-storage-arrange-equip-briefs-db.txt
    # (item ID 0 is LeatherBoots; lot NULL is written 1)
    admin = admin_id()

    Replay.Items.assert_database(
      cen: [{17, 100_680}, {18, 0}],
      storage_cen: [{admin, 0}],
      items: [
        {{:character, 17},
         [{8, 10, 200, 1}, {8, 12, 250, 1}, {9, 0, 3500, 19}, {9, 3, 352, 1}, {9, 4, 0, 1}, {12, 0, 31_000, 1}]},
        {{:character, 18}, [{9, 0, 46_003, 1}, {12, 0, 31_000, 1}]},
        {{:account, admin}, [{6, 0, 750, 1}, {6, 1, 3004, 1}, {6, 2, 3005, 1}]}
      ]
    )
  end
end
