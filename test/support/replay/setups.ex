defmodule Replay.Setups do
  @moduledoc """
  One setup function per capture: it creates the state the capture starts from (accounts, characters).

  Rule of ADR 0008: public `Persistence` operations where one exists, a test-only factory otherwise, no database
  dumps. Every function creates the account `admin` (the client sends the MD5 text of the password) and the
  characters its capture starts with.

  Item instances and cen go through `Factory` (`Factory.item_instance/2` with `TestClock`, the clock of every replay,
  so that a stored end time does not depend on the time zone of the host), from the `0x1047` of a login burst
  (`Replay.Items.from_burst/3`, read from the transcript at run time) or from a database snapshot of the
  reconstruction written out here (`Replay.Items.with_attrs/2`). The exception of ADR 0008, "Starting state": a
  setup may seed the outcome of something that precedes every compared item packet (`&levelup`, `&fullpoint`, the
  mushroom house the original creates at a first map login); the replay test leaves the cause unsent and defers the
  fields that show the earlier state by index.
  """

  import Ecto.Query

  # the attribute bytes of the mushroom house 31000 in every burst
  @mushroom_house <<0xFF, 0xEC, 0xBB, 0x76>>
  @account_b_password "098f6bcd4621d373cade4e832627b4f6"

  @doc "Setup of `re-data/captures/26_11_15_login-logout.md`. The account `admin` and the character `Test1235`."
  @spec login_logout() :: :ok
  def login_logout, do: accounts() |> test1235()

  @doc "Setup of `re-data/captures/26_11_15_login-errors.md`. The account `admin` and the character `Test1235`."
  @spec login_errors() :: :ok
  def login_errors, do: accounts() |> test1235()

  @doc "Setup of `re-data/captures/26_11_15_create-char.md`. The account `admin` and the character `Test1235`."
  @spec create_char() :: :ok
  def create_char, do: accounts() |> test1235()

  @doc """
  Setup of `re-data/captures/26_11_15_37_login-heartbeat-refusals-delete.md`. The account `admin` with the characters
  `Test1235` and `Test2`, and account B `testaccountB` (blocked, then not login-able, by the test).
  """
  @spec login_heartbeat_refusals_delete() :: :ok
  def login_heartbeat_refusals_delete do
    account_id = accounts()
    {:ok, _} = Persistence.create_account("testaccountB", "098f6bcd4621d373cade4e832627b4f6")

    :ok =
      test1235(account_id, %{kq_x: 6502, kq_y: 10_199, kq_date: ~U[2026-11-15 09:44:23Z]}, [{10, 1250}])

    test2(account_id, %{level: 8, kq_x: 6652, kq_y: 8601, kq_date: ~U[2026-11-15 11:06:59Z]})
  end

  @doc """
  Setup of `re-data/captures/26_11_16_37b_char-select-rename-refusals.md`. The account `admin` and the characters
  `Test1235`, `Test2` and `X37-Ren` (created as `X37Del` in capture 37 and renamed by the capture's prep). The rename
  right of `Test2` is not set up: character rename is milestone 2.
  """
  @spec char_select_rename_refusals() :: :ok
  def char_select_rename_refusals do
    account_id = accounts()

    :ok =
      test1235(account_id, %{kq_x: 5771, kq_y: 8796, kq_date: ~U[2026-11-16 10:21:06Z]}, [{10, 1250}])

    :ok = test2(account_id, %{level: 33, kq_x: 5758, kq_y: 8789, kq_date: ~U[2026-11-15 18:51:23Z]})

    _ =
      Factory.character(account_id, %{
        id: 7,
        slot: 2,
        name: "X37-Ren",
        race: 1,
        class: 21,
        gender: 1,
        hair: 4,
        tutorial_state: 0,
        kq_date: ~U[2026-11-15 16:08:48Z]
      })

    :ok
  end

  @doc """
  Setup of `re-data/captures/26_11_15_idle_in_world.md`. The account `admin` and the character `Test1235` with the
  stored values the capture's 0x1038 shows (experience, position, HP, SP, money, stones) and the items of the
  `0x1047` of its login burst (`zone#1`).
  """
  @spec idle_in_world() :: :ok
  def idle_in_world do
    t = transcript("26_11_15_idle_in_world")

    :ok =
      accounts()
      |> test1235(
        %{
          kq_x: 6477,
          kq_y: 9844,
          kq_date: ~U[2026-11-13 11:57:15Z],
          exp: 10,
          login_x: 6477,
          login_y: 9844,
          hp: 3043,
          sp: 2851,
          money: 99_999_634_524,
          hp_stones: 386,
          sp_stones: 364
        },
        []
      )

    seed(burst(t, "zone#1", 2))
  end

  @doc """
  Setup of `re-data/captures/26_11_15_walk-run-portals.md`. The account `admin` and the character `Test1235` with the
  stored values the capture's 0x0C14 and 0x1038 show (Kingdom Quest place and date, experience, position, HP, SP,
  money, stones) and the items of the `0x1047` of its first login burst (`zone#1`; the one equipped weapon 1250).
  """
  @spec walk_run_portals() :: :ok
  def walk_run_portals do
    t = transcript("26_11_15_walk-run-portals")

    :ok =
      accounts()
      |> test1235(
        %{
          kq_x: 5926,
          kq_y: 8346,
          kq_date: ~U[2026-11-15 09:14:46Z],
          exp: 10,
          login_x: 5926,
          login_y: 8346,
          hp: 3033,
          sp: 2841,
          money: 99_999_634_524,
          hp_stones: 386,
          sp_stones: 364
        },
        []
      )

    seed(burst(t, "zone#1", 2))
  end

  @doc """
  Setup of `re-data/captures/26_11_16_38_session-loss-kicks-char-select.md`. The account `admin` and the three
  characters its first 0x0C14 lists; `Test1235` with the stored values its first 0x1038 shows and the items of the
  `0x1047` of its first login burst (`zone#1`).
  """
  @spec session_loss_kicks_char_select() :: :ok
  def session_loss_kicks_char_select do
    t = transcript("26_11_16_38_session-loss-kicks-char-select")
    account_id = accounts()

    :ok =
      test1235(
        account_id,
        %{
          kq_x: 5763,
          kq_y: 8762,
          kq_date: ~U[2026-11-15 19:00:42Z],
          exp: 13,
          login_x: 5763,
          login_y: 8762,
          hp: 3033,
          sp: 2794,
          money: 99_999_634_524,
          hp_stones: 386,
          sp_stones: 364
        },
        []
      )

    :ok = seed(burst(t, "zone#1", 2))

    :ok = test2(account_id, %{level: 33, kq_x: 5758, kq_y: 8789, kq_date: ~U[2026-11-15 18:51:23Z]})

    _ =
      Factory.character(account_id, %{
        id: 7,
        slot: 2,
        name: "X37Del",
        race: 1,
        class: 21,
        gender: 1,
        hair: 4,
        tutorial_state: 0,
        kq_date: ~U[2026-11-15 16:08:48Z]
      })

    :ok
  end

  @doc """
  Setup of `re-data/captures/26_11_21_45_walk-sit-emote-stop-shout-whisper-cast-abort.md`. The account `admin` with
  the four characters its 0x0C14 lists (`X45A` in slot 3) and the account `testaccountB` with its two (`X45B` in
  slot 1); `X45A` and `X45B` with the stored values their 0x1038 shows (level, experience, position, HP, SP, stones)
  and the items of the `0x1047` of their login bursts (`zone#1` for `X45A`, `zone#2` for `X45B`).
  """
  @spec walk_sit_emote() :: :ok
  def walk_sit_emote do
    t = transcript("26_11_21_45_walk-sit-emote-stop-shout-whisper-cast-abort")
    account_id = accounts()

    :ok =
      test1235(account_id, %{kq_x: 5756, kq_y: 8745, kq_date: ~U[2026-11-16 10:54:42Z]}, [{10, 1250}])

    :ok = test2(account_id, %{level: 33, kq_x: 5758, kq_y: 8789, kq_date: ~U[2026-11-16 10:53:06Z]})

    x37 =
      Factory.character(account_id, %{
        id: 7,
        slot: 2,
        name: "X37Del",
        level: 2,
        race: 1,
        class: 21,
        gender: 1,
        hair: 4,
        kq_map: "RouN",
        kq_x: 6596,
        kq_y: 6931,
        kq_date: ~U[2026-11-21 11:56:58Z]
      })

    _ = Factory.item(x37.id, 12, 57_363)

    _ =
      Factory.character(account_id, %{
        id: 15,
        slot: 3,
        name: "X45A",
        level: 40,
        admin_level: 100,
        race: 1,
        class: 21,
        gender: 1,
        hair: 4,
        exp: 1_389_279,
        login_x: 6397,
        login_y: 9849,
        hp: 48,
        sp: 46,
        hp_stones: 15,
        sp_stones: 11,
        kq_map: "RouN",
        kq_x: 6397,
        kq_y: 9849,
        kq_date: ~U[2026-11-21 17:23:57Z]
      })

    {:ok, b_id} = Persistence.create_account("testaccountB", "098f6bcd4621d373cade4e832627b4f6")

    x14 =
      Factory.character(b_id, %{
        id: 8,
        slot: 0,
        name: "X14B",
        race: 3,
        class: 16,
        hair: 1,
        hair_color: 1,
        face: 4,
        kq_map: "RouN",
        kq_x: 6431,
        kq_y: 8801,
        kq_date: ~U[2026-11-15 17:44:03Z]
      })

    _ = Factory.item(x14.id, 12, 1750)

    _ =
      Factory.character(b_id, %{
        id: 16,
        slot: 1,
        name: "X45B",
        level: 40,
        admin_level: 100,
        race: 2,
        class: 14,
        exp: 1_389_279,
        login_x: 6843,
        login_y: 9850,
        hp: 46,
        sp: 24,
        hp_stones: 13,
        sp_stones: 10,
        kq_date: ~U[2026-11-21 17:22:02Z]
      })

    seed(burst(t, "zone#1", 15) ++ burst(t, "zone#2", 16))
  end

  @doc """
  Setup of `re-data/captures/26_11_15_14_second-client-in-sight.md`. The account `admin` with the three characters
  its 0x0C14 lists, `Test1235` with the stored values its first 0x1038 shows (experience, position, HP, SP, money,
  stones) and the items of the `0x1047` of its login burst (`zone#1`), and the account `testaccountB` without a
  character: B creates `X14B` in the capture (0x1401). The capture gave it character number 8; the highest id here is
  7, so the next one is 8. Its weapon is seeded before its map login (`second_client_tutorial_weapon/0`).
  """
  @spec second_client_in_sight() :: :ok
  def second_client_in_sight do
    t = transcript("26_11_15_14_second-client-in-sight")
    account_id = accounts()

    :ok =
      test1235(
        account_id,
        %{
          kq_x: 6502,
          kq_y: 10_199,
          kq_date: ~U[2026-11-15 09:44:23Z],
          exp: 13,
          login_x: 6443,
          login_y: 9850,
          hp: 3033,
          sp: 2794,
          money: 99_999_634_524,
          hp_stones: 386,
          sp_stones: 364
        },
        []
      )

    :ok = seed(burst(t, "zone#1", 2))

    :ok = test2(account_id, %{level: 8, kq_x: 6652, kq_y: 8601, kq_date: ~U[2026-11-15 11:06:59Z]})

    _ =
      Factory.character(account_id, %{
        id: 7,
        slot: 2,
        name: "X37Del",
        race: 1,
        class: 21,
        gender: 1,
        hair: 4,
        tutorial_state: 0,
        kq_date: ~U[2026-11-15 16:08:48Z]
      })

    {:ok, _b} = Persistence.create_account("testaccountB", "098f6bcd4621d373cade4e832627b4f6")
    :ok
  end

  @doc """
  Seed of the exception of ADR 0008 for `26_11_15_14_second-client-in-sight`, run before B's `0x1801` (index 191):
  the worn item of the `0x1047` of B's login burst (`zone#2`), weapon 1750 in slot 12. The original gives it at the
  tutorial skip `0x1111 {1}` (`DEFAULT_ITEM` of `TutorialCharacterData.txt`, D02 §8); the rebuild's skip gives no
  item. `X14B` is created in the capture, so `second_client_in_sight/0` cannot seed it.
  """
  @spec second_client_tutorial_weapon() :: :ok
  def second_client_tutorial_weapon do
    t = transcript("26_11_15_14_second-client-in-sight")

    id =
      Persistence.Repo.active().one!(
        from(c in Persistence.Character, where: c.world_id == 0 and c.name == ^"X14B", select: c.id)
      )

    seed(for %{box: 8} = seed <- burst(t, "zone#2", id), do: seed)
  end

  @doc """
  Setup of `re-data/captures/26_11_15_21_items-drop-split-storage-use-shop.md` (two clients). The account `admin`
  with `Test1235`, `Test2` (the player) and `X37Del`, and the account `testaccountB` with `X14B`. The items of
  `Test2` and `X14B` come from the `0x1047` of their login bursts (`zone#1`, `zone#2`). Seeds of the exception of
  ADR 0008: `Test2` has level 33, HP 633 and SP 738 (the outcome of `&levelup 25` at 135 s and `&fullpoint` at
  146 s; the capture starts with level 8, HP 140, SP 165).
  """
  @spec items_drop_split_storage_use_shop() :: :ok
  def items_drop_split_storage_use_shop do
    t = transcript("26_11_15_21_items-drop-split-storage-use-shop")
    admin = accounts()
    :ok = test1235(admin, %{kq_x: 6373, kq_y: 6683, kq_date: ~U[2026-11-15 16:42:58Z]}, [{10, 1250}])

    _ =
      Factory.character(admin, %{
        id: 5,
        slot: 1,
        name: "Test2",
        race: 1,
        class: 6,
        hair: 2,
        hair_color: 1,
        face: 4,
        admin_level: 100,
        level: 33,
        exp: 35,
        hp: 633,
        sp: 738,
        hp_stones: 12,
        sp_stones: 9,
        money: 99_378,
        login_x: 6484,
        login_y: 8683,
        kq_map: "RouN",
        kq_x: 6484,
        kq_y: 8683,
        kq_date: ~U[2026-11-15 17:15:53Z]
      })

    seed(burst(t, "zone#1", 5))
    _ = x37del(admin, %{login_map: "RouT", tutorial_state: 0, kq_date: ~U[2026-11-15 16:08:48Z]})
    {:ok, b} = Persistence.create_account("testaccountB", @account_b_password)

    _ =
      Factory.character(b, %{
        id: 8,
        slot: 0,
        name: "X14B",
        race: 3,
        class: 16,
        hair: 1,
        hair_color: 1,
        face: 4,
        exp: 3,
        hp: 42,
        sp: 46,
        hp_stones: 10,
        sp_stones: 14,
        login_x: 6625,
        login_y: 9830,
        kq_map: "RouN",
        kq_x: 6625,
        kq_y: 9830,
        kq_date: ~U[2026-11-15 17:00:11Z]
      })

    seed(burst(t, "zone#2", 8))
  end

  @doc """
  Setup of `re-data/captures/26_11_15_21c_expired-item.md`. The account `admin` with `Test1235` (the player, with the
  stored values its 0x1038 shows and the 31 items of the `0x1047` of its login burst, the equipped weapon 1250
  among them), `Test2` and `X37Del`.
  """
  @spec expired_item() :: :ok
  def expired_item do
    t = transcript("26_11_15_21c_expired-item")
    admin = accounts()

    :ok =
      test1235(
        admin,
        %{
          kq_x: 5780,
          kq_y: 8805,
          kq_date: ~U[2026-11-15 18:54:06Z],
          exp: 13,
          login_x: 5780,
          login_y: 8805,
          hp: 3033,
          sp: 2794,
          money: 99_999_634_524,
          hp_stones: 386,
          sp_stones: 364
        },
        []
      )

    seed(burst(t, "zone#1", 2))
    :ok = test2(admin, %{level: 33, kq_x: 5758, kq_y: 8789, kq_date: ~U[2026-11-15 18:51:23Z]})
    _ = x37del(admin, %{login_map: "RouT", tutorial_state: 0, kq_date: ~U[2026-11-15 16:08:48Z]})
    :ok
  end

  @doc """
  Setup of `re-data/captures/26_11_16_46_items-merge-buyback-refusals.md`. The account `admin` with `Test1235`,
  `Test2`, `X37Del` and `X46A` (the player); the items are the snapshot "after prep" of
  `re-data/captures/26_11_16_46_items-merge-buyback-refusals-db.txt`, with the attributes of the `0x1047` of the
  login burst. The account storage rows are not stored until issue 183; storage cen is 0. Seed of the exception of
  ADR 0008: the mushroom house 31000 in box 12 slot 0 of `X46A`, which the original creates at this first map
  login.
  """
  @spec items_merge_buyback_refusals() :: :ok
  def items_merge_buyback_refusals do
    t = transcript("26_11_16_46_items-merge-buyback-refusals")
    admin = accounts()
    :ok = test1235(admin, %{kq_x: 5756, kq_y: 8745, kq_date: ~U[2026-11-16 10:54:42Z]}, [{10, 1250}])
    :ok = test2(admin, %{level: 33, kq_x: 5758, kq_y: 8789, kq_date: ~U[2026-11-16 10:53:06Z]})
    x37 = x37del(admin, %{kq_date: ~U[2026-11-15 16:08:48Z]})
    _ = Factory.item(x37.id, 12, 57_363)

    _ =
      Factory.character(admin, %{
        id: 11,
        slot: 3,
        name: "X46A",
        level: 20,
        admin_level: 100,
        race: 1,
        class: 21,
        gender: 1,
        hair: 4,
        exp: 33_843,
        hp: 48,
        sp: 46,
        hp_stones: 15,
        sp_stones: 11,
        money: 1000,
        login_x: 5300,
        login_y: 7450,
        kq_date: ~U[2026-11-16 17:34:57Z]
      })

    rows = [
      {{:character, 11}, 9, 0, 46_003, 1},
      {{:account, admin}, 6, 0, 750, 1},
      {{:account, admin}, 6, 1, 3004, 1},
      {{:account, admin}, 6, 2, 3005, 1}
    ]

    seed(Replay.Items.with_attrs(rows, burst(t, "zone#1", 11)))
    seed([%{owner: {:character, 11}, box: 12, slot: 0, item_id: 31_000, lot: 1, attr: @mushroom_house}])
  end

  @doc """
  Setup of `re-data/captures/26_12_04_53_items-bound-storage-arrange-equip-briefs.md` (two clients). The account
  `admin` with `Test1235`, `Test2`, `X37Del` and `X53A` (player A), and the account `testaccountB` with `X14B` and
  `X53B` (player B); the items are the snapshot "after s22" of its `-db.txt`, with the attributes of the `0x1047`
  of the login bursts (`zone#1` for `X53A`, `zone#2` for `X53B`). The account storage rows are not stored until
  issue 183. Seed of the exception of ADR 0008: the mushroom house 31000 in box 12 slot 0 of `X53B`, which its
  first burst does not show.
  """
  @spec items_bound_storage_arrange_equip_briefs() :: :ok
  def items_bound_storage_arrange_equip_briefs do
    t = transcript("26_12_04_53_items-bound-storage-arrange-equip-briefs")
    admin = accounts()
    :ok = test1235(admin, %{kq_x: 5756, kq_y: 8745, kq_date: ~U[2026-11-16 10:54:42Z]}, [{10, 1250}])
    :ok = test2(admin, %{level: 33, kq_x: 5758, kq_y: 8789, kq_date: ~U[2026-11-16 10:53:06Z]})

    x37 =
      x37del(admin, %{level: 2, kq_map: "RouN", kq_x: 6596, kq_y: 6931, kq_date: ~U[2026-11-21 11:56:58Z]})

    _ = Factory.item(x37.id, 12, 57_363)

    _ =
      Factory.character(admin, %{
        id: 17,
        slot: 3,
        name: "X53A",
        level: 40,
        admin_level: 100,
        race: 1,
        class: 3,
        gender: 1,
        hair: 4,
        exp: 1_389_279,
        hp: 52,
        sp: 10,
        hp_stones: 15,
        sp_stones: 7,
        money: 1000,
        login_x: 5300,
        login_y: 7450,
        kq_map: "RouN",
        kq_x: 5300,
        kq_y: 7450,
        kq_date: ~U[2026-12-06 17:52:30Z]
      })

    {:ok, b} = Persistence.create_account("testaccountB", @account_b_password)

    x14 =
      Factory.character(b, %{
        id: 8,
        slot: 0,
        name: "X14B",
        race: 3,
        class: 16,
        hair: 1,
        hair_color: 1,
        face: 4,
        kq_map: "RouN",
        kq_x: 6431,
        kq_y: 8801,
        kq_date: ~U[2026-11-15 17:44:03Z]
      })

    _ = Factory.item(x14.id, 12, 1750)

    _ =
      Factory.character(b, %{
        id: 18,
        slot: 1,
        name: "X53B",
        level: 40,
        admin_level: 100,
        race: 3,
        class: 16,
        exp: 1_389_279,
        hp: 42,
        sp: 46,
        hp_stones: 11,
        sp_stones: 15,
        login_x: 5700,
        login_y: 7450,
        kq_date: ~U[2026-12-06 17:50:15Z]
      })

    rows = [
      {{:character, 17}, 9, 0, 3203, 50},
      {{:character, 17}, 9, 1, 3203, 40},
      {{:character, 17}, 9, 3, 3501, 10},
      {{:character, 17}, 12, 0, 31_000, 1},
      {{:character, 18}, 9, 0, 46_003, 1},
      {{:account, admin}, 6, 0, 750, 1},
      {{:account, admin}, 6, 1, 3004, 1},
      {{:account, admin}, 6, 2, 3005, 1},
      {{:account, admin}, 6, 3, 3203, 20}
    ]

    seed(Replay.Items.with_attrs(rows, burst(t, "zone#1", 17) ++ burst(t, "zone#2", 18)))
    seed([%{owner: {:character, 18}, box: 12, slot: 0, item_id: 31_000, lot: 1, attr: @mushroom_house}])
  end

  @doc """
  Setup of `re-data/captures/26_11_15_buy-equip-storage-sell.md`. The account `admin` with `Test1235` and `Test2`
  (the player), whose items come from the `0x1047` of its login burst. Seeds of the exception of ADR 0008: `Test2`
  has level 8, HP 140 and SP 165 (the outcome of `&levelup 3` at 30 s; the capture starts with level 5, HP 28,
  SP 78).
  """
  @spec buy_equip_storage_sell() :: :ok
  def buy_equip_storage_sell do
    t = transcript("26_11_15_buy-equip-storage-sell")
    admin = accounts()
    :ok = test1235(admin, %{kq_x: 6502, kq_y: 10_199, kq_date: ~U[2026-11-15 09:44:23Z]}, [{10, 1250}])

    _ =
      Factory.character(admin, %{
        id: 5,
        slot: 1,
        name: "Test2",
        race: 1,
        class: 6,
        hair: 2,
        hair_color: 1,
        face: 4,
        admin_level: 100,
        level: 8,
        exp: 30,
        hp: 140,
        sp: 165,
        hp_stones: 13,
        sp_stones: 10,
        money: 99_440,
        login_x: 5724,
        login_y: 8768,
        kq_map: "RouN",
        kq_x: 5724,
        kq_y: 8768,
        kq_date: ~U[2026-11-15 11:01:11Z]
      })

    seed(burst(t, "zone#1", 5))
  end

  defp transcript(name), do: Replay.Transcript.read!(Path.expand("../../replay/transcripts/#{name}.txt", __DIR__))

  defp burst(transcript, conn, character_id), do: Replay.Items.from_burst(transcript, conn, {:character, character_id})

  defp seed(seeds) do
    Enum.each(seeds, &Factory.item_instance(&1, TestClock))
    :ok
  end

  # "X37Del" of capture 37; `attrs` override.
  defp x37del(account_id, attrs) do
    Factory.character(
      account_id,
      Map.merge(%{id: 7, slot: 2, name: "X37Del", race: 1, class: 21, gender: 1, hair: 4}, attrs)
    )
  end

  defp test2(account_id, attrs) do
    character =
      Factory.character(
        account_id,
        Map.merge(
          %{id: 5, slot: 1, name: "Test2", race: 1, class: 6, hair: 2, hair_color: 1, face: 4, kq_map: "RouN"},
          attrs
        )
      )

    _ = Factory.item(character.id, 12, 751)
    :ok
  end

  defp accounts do
    :ok = TestSessions.wait_none()
    Persistence.Repo.active().query!("DELETE FROM accounts")
    {:ok, id} = Persistence.create_account("admin", "21232f297a57a5a743894a0e4a801fc3")
    id
  end

  # "Test1235" as in `login-logout` and `create-char`; a later capture overrides what changed since. Admin level 100:
  # every Zone connection of it has 0x10C6 {100}.
  defp test1235(
         account_id,
         attrs \\ %{kq_x: 6477, kq_y: 9844, kq_date: ~U[2026-11-13 11:57:15Z]},
         items \\ [{10, 1250}, {8, 35_740}, {25, 30_817}]
       ) do
    character =
      Factory.character(
        account_id,
        Map.merge(
          %{
            id: 2,
            name: "Test1235",
            level: 120,
            race: 2,
            class: 11,
            gender: 1,
            hair: 4,
            kq_map: "RouN",
            admin_level: 100
          },
          attrs
        )
      )

    for {slot, item_id} <- items, do: Factory.item(character.id, slot, item_id)
    :ok
  end
end
