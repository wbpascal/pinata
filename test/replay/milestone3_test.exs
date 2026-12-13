defmodule Replay.Milestone3Test do
  # The harness swaps the global clock source and the setups write the database, so it cannot run async.
  use ExUnit.Case, async: false

  alias Proto.Packets, as: P

  @moduletag capture_log: true

  # The client opcodes of milestone 3 (issue 167, point 3): the NPC click, the NPC menu answer and the end of trade,
  # buy, sell, drop, pick-up, move, split, equip, ring equip, unequip, use, use abort, deposit, withdraw, auto-arrange,
  # storage close, buy-back and the soul stones (buy and use, HP and SP). No item replay leaves one of them unsent or
  # replaces it.
  @item_opcodes [0x200A, 0x200B, 0x201D, 0x3003, 0x3006, 0x3007, 0x3009, 0x300B, 0x300D, 0x300F, 0x3010, 0x3012] ++
                  [0x3015, 0x3019, 0x301C, 0x301E, 0x304A, 0x304D, 0x3059, 0x5001, 0x5002, 0x5007, 0x5009]

  defp replay(name, setup, stop, opts) do
    apply(Replay.Setups, setup, [])
    transcript = "transcripts/#{name}.txt" |> Path.expand(__DIR__) |> Replay.Transcript.read!()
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
end
