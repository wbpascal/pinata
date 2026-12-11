defmodule Replay.Milestone3Test do
  # The harness swaps the global clock source and the setups write the database, so it cannot run async.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Proto.Packets, as: P

  @moduletag capture_log: true

  # The client opcodes of milestone 3: no replay may leave one unsent or replace it (issue 167, point 3).
  @item_opcodes [
    # shop: buy, sell
    0x3003,
    0x3006,
    # drop, pick-up
    0x3007,
    0x3009,
    # move (also into and out of the account storage), split
    0x300B,
    0x300D,
    # equip, ring equip, unequip
    0x300F,
    0x3010,
    0x3012,
    # use, use abort
    0x3015,
    0x3019,
    # auto-arrange
    0x304A,
    # buy-back
    0x3059,
    # storage: deposit, withdraw, close
    0x301C,
    0x301E,
    0x304D,
    # soul stones: buy HP, buy SP, use HP, use SP
    0x5001,
    0x5002,
    0x5007,
    0x5009,
    # the NPC click, the menu answer that opens a shop or the storage, and the end of trade
    0x200A,
    0x201D,
    0x200B
  ]

  # the transcript, its 0x3C08 in page order (Pinata sends the pages 0 to 3, the original in the order of its
  # database answers)
  defp read(name),
    do:
      "transcripts/#{name}.txt"
      |> Path.expand(__DIR__)
      |> Replay.Transcript.read!()
      |> Replay.Items.storage_pages_in_order()

  # the indices of the server packets with one of the opcodes, without `except`
  defp server(transcript, opcodes, except \\ []) do
    for %{dir: :server, opcode: opcode, index: i} <- transcript.packets, opcode in opcodes, i not in except, do: i
  end

  defp admin_id, do: Persistence.Repo.active().one!(from a in "accounts", where: a.name == "admin", select: a.id)

  @doc false
  @spec npc?(String.t() | nil, non_neg_integer()) :: boolean()
  def npc?(map, mob_id) do
    Enum.any?(GameData.lookup(GameData.ShineNpc, :map, map), fn row ->
      Enum.any?(GameData.lookup(GameData.MobInfo, :inx_name, row.mob_name), &(&1.id == mob_id))
    end)
  end

  # The map-entry placeholders and the monsters, as in milestone2_test.exs (docs/technical/testing.md, "Deferrals of
  # idle_in_world").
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

  @from "the address of the capture's client in the \"From\" notice; the rebuild sends the address of the test client. No milestone removes it"
  @admin_race "order race of the original: &adminlevel sent right after 0x1803 is answered inside the 0x1803 burst; the rebuild answers after it (test/gm_command_test.exs). No milestone removes it"
  @prison_race "order race of the original: its 0x7C07 comes between 0x7005 and 0x700D; the rebuild answers in request order (test/map_entry_test.exs). No milestone removes it"
  @kq_race "order race of the original (its 0x581C comes after the WorldManager burst) and the Kingdom Quest list 0x581D (Kingdom Quest); the answer is checked by test/map_entry_test.exs"
  @inventory_race "order race of the original: 0x302C and 0x3020 sent before the end of the 0x1803 burst are answered inside it; the rebuild answers after it (test/map_entry_test.exs). No milestone removes it"
  @target "0x2401 target select of the NPC click and its 0x2402 (combat)"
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
    @entry ++
      [
        {:payload, [93], P.ActNoticeCmd, :all, 2, @from},
        {:unsent, 48, [99], 2, @admin_race},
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
        {:unsent, 178, [181], 4, @target},
        {:unsent, 263, [266], 4, @target},
        {:unsent, 588, [591], 4, @target},
        {:unsent, 715, [718], 4, @target},
        {:unsent, 825, [828], 4, @target},
        {:unsent, 937, [940], 4, @target},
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
    t = read("26_11_16_46_items-merge-buyback-refusals")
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
end
