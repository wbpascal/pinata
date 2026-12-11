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
  # The harness swaps the global clock source, so it cannot run async.
  use ExUnit.Case, async: false

  alias Proto.Packets, as: P
  alias Replay.Milestone3Test.Unbuilt, as: U

  @moduletag capture_log: true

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

  # The client packets of milestone 3 (issue 167, point 3): NPC click, menu answer and end of trade, the server menu
  # answer (drop and destroy), buy, sell, drop, pick-up, move, split, equip (both), unequip, use, deposit and withdraw
  # cen, auto-arrange, storage close, buy-back, soul stone purchase and use.
  @milestone3_opcodes [0x200A, 0x200B, 0x201D, 0x3C02, 0x3003, 0x3006, 0x3007, 0x3009, 0x300B, 0x300D, 0x300F, 0x3010] ++
                        [0x3012, 0x3015, 0x301C, 0x301E, 0x304A, 0x304D, 0x3059, 0x5001, 0x5002, 0x5007, 0x5009]

  defp read(name), do: "transcripts/#{name}.txt" |> Path.expand(__DIR__) |> Replay.Transcript.read!()

  @doc false
  @spec npc?(String.t() | nil, non_neg_integer()) :: boolean()
  def npc?(map, mob_id) do
    Enum.any?(GameData.lookup(GameData.ShineNpc, :map, map), fn row ->
      Enum.any?(GameData.lookup(GameData.MobInfo, :inx_name, row.mob_name), &(&1.id == mob_id))
    end)
  end

  # What every map entry of the item captures needs: the placeholders of later milestones in the entry bursts, the
  # monsters, abstates. The same entries as @deferrals and @in_world of test/replay/milestone2_test.exs and the
  # module-wide ones of its scenario 14.
  @entry [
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

  @from "the address of the capture's client in the \"From\" notice; the rebuild sends the address of the test client. No milestone removes it"
  @box_12 "box 12 of 0x1047: the mini-house items (the mushroom house 31000) are not loaded; the rebuild sends no box 12, as the original for an empty box (mini-house)"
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
      {:payload, from, P.ActNoticeCmd, :all, 2, @from},
      {:absent, box_12, 11, @box_12},
      {:absent, late_1035, 4, @late_1035}
    ]
  end

  # the server packets of one connection with one of the opcodes, between two indices
  defp between(transcript, conn, range, opcodes) do
    for p <- transcript.packets, p.index in range, p.conn == conn, p.dir == :server, p.opcode in opcodes, do: p.index
  end

  @prison_race "order race of the original: its 0x7C07 comes between 0x7005 and 0x700D; the rebuild answers in request order (test/map_entry_test.exs)"
  @kq_race "order race of the original (its 0x581C comes after the WorldManager burst) and the Kingdom Quest list 0x581D (Kingdom Quest); the answer is checked by test/map_entry_test.exs"
  @admin_race "order race of the original: &adminlevel sent right after 0x1803 is answered inside the 0x1803 burst; the rebuild answers after it (test/gm_command_test.exs)"
  @inventory_race "order race of the original: 0x302C and 0x3020 sent before the end of the 0x1803 burst are answered inside it; the rebuild answers after it (test/map_entry_test.exs)"
  @seeded "exception of ADR 0008, \"Starting state\" (issue 167, point 6): the setup seeds Test2 with level 33, HP 633 and SP 738, the outcome of &levelup 25 at 135 s and &fullpoint at 146 s; this field shows the state before them (level 8, HP 140, SP 165)"
  @combat "0x2401 target select, 0x2408, the attacks 0x242B, 0x2432 and the skill 0x2440 (combat); their answers are stand-ins above"
  @order "the HP change counter counts the HP changes of the fights (combat); the HP is compared"
  @ring "the random options of a SkullRing made by &makeitem (issue 167, point 10): the captured ring rolled one option, so its attribute is 3 bytes longer than the rebuild's, which rolls none; the whole packet is accepted"
  @ring_max "the random options of the two SkullRings raise max HP from 633 to 663 at the equips at 805 s and 810 s (parameters from equipment); the rebuild's max HP stays 633"
  @p02_b31 "P02-B31 fixed (issue 196): the click on the NPC with mob id 9361 at 1095 s (3504) does not replace the open Blacksmith James, so the buy-back of handle 5 at 3552 works (0x1033, 0x3001, 0x305D, 0x305A) where the original refuses all 19 with 0x3671; the later 18 are refused because the entry is gone. No milestone removes it"
  @spot "the ground spot is the dropper's server position at the confirmation, or a random point of the next ring when it is taken (the boots at 4304): the original's mover stood up to 4 units from the rebuild's (tick phase, handling delay, as for 0x3C01 in Replay.Masks); test/drop_test.exs compares the spot at a set position"
  @handling "the server position of a mover at the instant of a request: the original handled the packet up to 45 ms after its capture line (the relay's own delay bounds it), one unit at run speed is 8 ms; test/movement_test.exs compares these fields with capture 45 at a set clock"
  @border "the sight border of an NPC (1600 units): the original's server position of a runner differs from the rebuild's by its tick phase and handling delay, so a run along the border crosses it at other instants. No milestone removes it"

  @scenario_21_deferrals [
    # -- the entries: order races of the original, as in the milestone 2 tests
    {:unsent, 49, [52], 2, @prison_race},
    {:unsent, 188, [191], 2, @prison_race},
    {:unsent, 53, [118, 119, 120, 121], 10, @kq_race},
    {:unsent, 199, [207, 208, 209, 210], 10, @kq_race},
    {:unsent, 55, [108], 2, @admin_race},
    {:unsent, 205, [266], 2, @inventory_race},
    {:unsent, 206, [274], 2, @inventory_race},
    {:absent, [264], 4,
     "the 0x2013 {B} the original sends to the players in sight inside 0x1803, between the abstate packets of the login protection; its cause is not reconstructed"},
    {:payload, [245, 247], P.BriefinfoMobCmd, :all, 4,
     "the list borders of B's entry: the original sends a full list of 28 (27 NPCs and one monster), the player list, then the rest (two NPCs and five monsters); the rebuild's lists hold no monsters, so its first list holds 28 NPCs and its second one (mobs). The two lists are not consecutive, so the :mobs deferral cannot join them"},
    # -- the seeded outcome of &levelup 25 and &fullpoint
    {:payload, [19], P.UserLoginworldAck, [:avatars, :level], 4, @seeded},
    {:payload, [29], P.CharClientBaseCmd, :level, 4, @seeded},
    {:payload, [29], P.CharClientBaseCmd, :hp, 4, @seeded},
    {:payload, [29], P.CharClientBaseCmd, :sp, 4, @seeded},
    {:payload, [125], P.BatHpchangeCmd, :hp, 4, @seeded},
    {:payload, [126], P.BatSpchangeCmd, :sp, 4, @seeded},
    {:payload, [246], P.BriefinfoCharacterCmd, [:chars, :level], 4, @seeded},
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
       @border},
    {:absent, [3204], 2,
     "the original shows NPC 29 a second time at 915.1 s, with the player 1600 units away by its own positions and running off; the rebuild's position did not come back inside. " <>
       @border},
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
      @entry ++
        @unbuilt ++
        computed(transcript) ++
        @scenario_21_deferrals ++
        fights ++ [level_up, {:payload, refused, P.ItemRepurchaseAck, :error, 3, @p02_b31}]

    Replay.assert_sent(transcript, @milestone3_opcodes, deferrals: deferrals)
    :ok = Replay.Setups.items_drop_split_storage_use_shop()

    Replay.assert_replay(transcript,
      stop: :end,
      endpoints: Replay.Topology.endpoints(),
      deferrals: deferrals,
      masks: @scenario_21_masks,
      late_ms: 200
    )
  end
end
