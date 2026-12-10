defmodule Persistence.MigrationsTest do
  # Tests of the inside of the boundary: they may call `Persistence.Repo.active/0`.
  # Stops and restarts the application and sets environment variables, so it cannot run async.
  use ExUnit.Case, async: false

  import Ecto.Query
  import ExUnit.CaptureIO

  @moduletag :tmp_dir
  @moduletag capture_log: true

  setup do
    url = System.get_env("DATABASE_URL")
    :ok = Application.stop(:pinata)
    unload_migrations()

    on_exit(fn ->
      System.put_env("DATABASE_URL", url)
      Application.delete_env(:pinata, :extra_migration_paths)
      _ = Application.stop(:pinata)
      :ok = Application.start(:pinata)
    end)

    %{url: url}
  end

  test "a pending migration", %{tmp_dir: tmp_dir, url: url} do
    File.write!(Path.join(tmp_dir, "29990101000000_probe.exs"), """
    defmodule Persistence.Repo.Migrations.Probe do
      use Ecto.Migration

      def change do
        create table(:migration_probe) do
          add :n, :integer
        end
      end
    end
    """)

    Application.put_env(:pinata, :extra_migration_paths, [tmp_dir])

    if String.starts_with?(url, "sqlite:") do
      System.put_env("DATABASE_URL", "sqlite:" <> Path.join(tmp_dir, "fresh.db"))
      assert :ok = Application.start(:pinata)
      assert {:ok, _} = Persistence.create_account("probe", "pw")
      assert %{rows: []} = Persistence.Repo.active().query!("SELECT * FROM migration_probe")
    else
      output = capture_io(:stderr, fn -> assert {:error, _} = Application.start(:pinata) end)
      assert output =~ "Persistence.Release.migrate()"
      assert output =~ "29990101000000"
    end
  end

  # ADR 0010: a database of a published version reaches the current one by its pending migrations.
  # SQLite: a fresh file at the published version, upgraded by the application start, read through `Persistence`.
  # PostgreSQL: the test database is shared and already migrated, so the upgrade runs in a scratch database
  # (`pinata_upgrade_test`) by the migrator alone and checks the copied rows; CI's test-postgres job also runs every
  # migration from empty. Both adapters check the partial unique indexes of `characters` (`assert_soft_delete/1`)
  # and that the old character has no soul stones (the counters exist since 0.1.0); on SQLite the soul stone
  # operations (`Persistence.buy_soul_stones/3`, `use_soul_stone/3`) run on the upgraded database.
  test "a database of version 0.1.0 upgrades", %{tmp_dir: tmp_dir, url: url} do
    # the last migration that version 0.1.0 contains
    upgrade(url, tmp_dir, "v0_1_0", 20_261_119_000_000, fn ->
      assert {:ok, [%{name: "Oldie"} = listed]} = Persistence.list_characters(0, 7)
      assert Persistence.Equipment.worn(listed.equipment) == [%{slot: 12, item_id: 250, upgrade: 3}]
    end)
  end

  test "a database of version 0.2.0 upgrades", %{tmp_dir: tmp_dir, url: url} do
    # the last migration that version 0.2.0 contains
    upgrade(url, tmp_dir, "v0_2_0", 20_261_126_000_000, fn -> :ok end)
  end

  test "an unknown URL scheme" do
    System.put_env("DATABASE_URL", "mysql://x")
    output = capture_io(:stderr, fn -> assert {:error, _} = Application.start(:pinata) end)
    assert output =~ "database.url"
  end

  # the restarted application compiles these migrations again; unload them to avoid the redefinition warning
  defp unload_migrations do
    alias Persistence.Repo.Migrations

    for module <-
          [Migrations.CreateAccounts, Migrations.CreateCharacters] ++
            [Migrations.AddCharacterPlayTime, Migrations.AddCharacterAdminLevel, Migrations.CreateGameLog] ++
            [Migrations.CreateItemInstances, Migrations.SoftDeleteCharacters, Migrations.AddCharacterRenameRight] ++
            [Migrations.CreateAccountStorages] do
      :code.purge(module)
      :code.delete(module)
    end
  end

  defp upgrade("sqlite:" <> _, tmp_dir, name, version, more) do
    db_url = "sqlite:" <> Path.join(tmp_dir, name <> ".db")
    System.put_env("DATABASE_URL", db_url)
    {:ok, repo} = Persistence.Repo.configure(db_url)

    {:ok, _, _} =
      Ecto.Migrator.with_repo(repo, fn repo ->
        Ecto.Migrator.run(repo, migrations(), :up, to: version)
        insert_old_rows(repo)
      end)

    unload_migrations()
    assert :ok = Application.start(:pinata)
    assert_copied(Persistence.Repo.active())
    assert_rename_right(Persistence.Repo.active())
    assert_account_storages(Persistence.Repo.active())
    assert {:ok, %{cen: 0, instances: []}} = Persistence.load_account_storage(0, 7)

    assert {:ok, [%{name: "Oldie", rename_right: false, rename_resets_relations: false}]} =
             Persistence.list_characters(0, 7)

    assert_soft_delete(Persistence.Repo.active())
    more.()
    assert {:ok, %{name: "Oldie", login_map: "Rou", admin_level: 0}} = Persistence.load_character(0, 7, 1)
    assert {:ok, %{instances: instances}} = Persistence.load_items(0, 7, 1)

    assert for(%{box: 8} = i <- instances, do: Map.take(i, [:slot, :item_id, :upgrade])) == [
             %{slot: 12, item_id: 250, upgrade: 3}
           ]

    assert %{rows: [["world_entered"]]} = game_log_types()

    # the soul stone counters exist since 0.1.0: the old character has none, and the two operations work
    assert {:ok, %{hp_stones: 0, sp_stones: 0, cen: 0}} = Persistence.load_items(0, 7, 1)
    owner = %{world_id: 0, account_id: 7, character_id: 1}
    assert :ok = Persistence.buy_soul_stones(owner, :hp, %{number: 2, price: 0, cen: 0, stones: 0})
    assert :ok = Persistence.use_soul_stone(owner, :hp, 2)
    assert {:ok, %{hp_stones: 1, sp_stones: 0}} = Persistence.load_items(0, 7, 1)
  end

  defp upgrade(url, _tmp_dir, _name, version, _more) do
    scratch = url |> URI.parse() |> Map.put(:path, "/pinata_upgrade_test") |> URI.to_string()
    opts = Ecto.Repo.Supervisor.parse_url(scratch)
    _ = Ecto.Adapters.Postgres.storage_down(opts)
    :ok = Ecto.Adapters.Postgres.storage_up(opts)
    on_exit(fn -> _ = Ecto.Adapters.Postgres.storage_down(opts) end)
    {:ok, repo} = Persistence.Repo.configure(scratch)

    {:ok, _, _} =
      Ecto.Migrator.with_repo(repo, fn repo ->
        Ecto.Migrator.run(repo, migrations(), :up, to: version)
        insert_old_rows(repo)
        unload_migrations()
        Ecto.Migrator.run(repo, migrations(), :up, all: true)
        assert_copied(repo)
        assert_rename_right(repo)
        assert_account_storages(repo)
        assert_soft_delete(repo)
        assert %{rows: [[0, 0]]} = repo.query!("SELECT hp_stones, sp_stones FROM characters WHERE id = 1")
      end)
  end

  defp migrations, do: Application.app_dir(:pinata, "priv/repo/migrations")

  defp insert_old_rows(repo) do
    byte = if repo.__adapter__() == Ecto.Adapters.Postgres, do: "'\\x00'", else: "x'00'"

    repo.query!("""
    INSERT INTO accounts (id, name, name_key, password_hash, password_salt, password_iterations)
    VALUES (7, 'Old', 'old', #{byte}, #{byte}, 1)
    """)

    repo.query!("""
    INSERT INTO characters (id, world_id, account_id, slot, name, name_key, login_map, race, class, gender,
                            hair, hair_color, face, kq_date, tutorial_state)
    VALUES (1, 0, 7, 0, 'Oldie', 'oldie', 'Rou', 0, 1, 0, 0, 0, 0, '2026-11-21T00:00:00Z', 0)
    """)

    repo.query!(
      "INSERT INTO items (character_id, storage, slot, item_id, upgrade, lot) VALUES (1, 8, 12, 250, 3, 1), (1, 9, 0, 3500, 0, 7)"
    )
  end

  # The old character has no rename right after the upgrade (SQLite returns 0 for false).
  defp assert_rename_right(repo) do
    assert %{rows: [[right, resets]]} =
             repo.query!("SELECT rename_right, rename_resets_relations FROM characters WHERE id = 1")

    assert right in [false, 0]
    assert resets in [false, 0]
  end

  # The table of the account storage cen exists and is empty after the upgrade; it accepts one row per world and
  # account and refuses a second.
  defp assert_account_storages(repo) do
    assert %{rows: []} = repo.query!("SELECT cen FROM account_storages")
    assert {:ok, _} = repo.query("INSERT INTO account_storages (world_id, account_id, cen) VALUES (0, 7, 5)")
    assert {:error, _} = repo.query("INSERT INTO account_storages (world_id, account_id, cen) VALUES (0, 7, 6)")
    assert %{rows: [[5]]} = repo.query!("SELECT cen FROM account_storages")
    repo.query!("DELETE FROM account_storages")
  end

  # The old character is live; the unique indexes of slot and name are partial: a deleted duplicate is accepted,
  # a live one is refused.
  defp assert_soft_delete(repo) do
    assert %{rows: [[nil]]} = repo.query!("SELECT deleted_at FROM characters WHERE id = 1")

    insert = fn id, slot, key, deleted_at ->
      repo.query("""
      INSERT INTO characters (id, world_id, account_id, slot, name, name_key, login_map, race, class, gender,
                              hair, hair_color, face, kq_date, tutorial_state, deleted_at)
      VALUES (#{id}, 0, 7, #{slot}, '#{key}', '#{key}', 'Rou', 0, 1, 0, 0, 0, 0, '2026-11-21T00:00:00Z', 0, #{deleted_at})
      """)
    end

    assert {:ok, _} = insert.(2, 0, "oldie", "'2026-11-22T00:00:00Z'")
    assert {:error, _} = insert.(3, 0, "other", "NULL")
    assert {:error, _} = insert.(4, 1, "oldie", "NULL")
  end

  # The rows of `items` are instances, in the order of character, box and slot; `items` is gone.
  defp assert_copied(repo) do
    rows = repo.all(from(i in Persistence.ItemInstance, order_by: i.id))

    assert Enum.map(
             rows,
             &{&1.world_id, &1.account_id, &1.character_id, &1.box, &1.slot, &1.item_id, &1.lot, &1.upgrade,
              &1.attributes}
           ) == [{0, 7, 1, 8, 12, 250, 1, 3, %{}}, {0, 7, 1, 9, 0, 3500, 7, 0, %{}}]

    [first, second] = rows
    assert first.id < second.id
    assert {:error, _} = repo.query("SELECT 1 FROM items")
  end

  defp game_log_types, do: Persistence.Repo.active().query!("SELECT type FROM game_log WHERE character_id = 1")
end
