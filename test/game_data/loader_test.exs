defmodule GameData.LoaderTest do
  use ExUnit.Case, async: true

  alias GameData.Loader

  @moduletag :tmp_dir

  defmodule Mob do
    @behaviour GameData.Schema
    defstruct [:id, :name]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv, "tables/t/mob.csv"},
        key: :id,
        columns: [id: {"ID", :integer}, name: {"Name", :string}],
        indexes: [],
        references: []
      }
    end
  end

  defmodule Drop do
    @behaviour GameData.Schema
    defstruct [:mob, :rate]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv, "tables/t/drop.csv"},
        key: :row,
        columns: [mob: {"Mob", :integer}, rate: {"Rate", :integer}],
        indexes: [:mob],
        references: [mob: Mob]
      }
    end
  end

  defmodule Single do
    @behaviour GameData.Schema
    defstruct [:value, :nope]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:shn, "shn/SingleData.shn"},
        key: :value,
        columns: [value: {"SingleDataValue", :string}, nope: {"Nope", :integer}],
        indexes: [],
        references: []
      }
    end
  end

  defmodule Kind do
    @behaviour GameData.Schema
    defstruct [:id, :kind]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv, "tables/t/kind.csv"},
        key: :id,
        columns: [id: {"ID", :integer}, kind: {"Kind", {:enum, %{0 => :none, 1 => :sword}}}],
        indexes: [],
        references: []
      }
    end
  end

  defmodule NamedMob do
    @behaviour GameData.Schema
    defstruct [:id, :name]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv, "tables/t/mob.csv"},
        key: :id,
        columns: [id: {"ID", :integer}, name: {"Name", :string}],
        indexes: [:name],
        references: []
      }
    end
  end

  defmodule Shop do
    @behaviour GameData.Schema
    defstruct [:item, :mob]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv, "tables/t/shop.csv"},
        key: :row,
        columns: [item: {"Item", :string}, mob: {"Mob", :integer}],
        indexes: [],
        references: [item: {NamedMob, :name}, mob: NamedMob]
      }
    end
  end

  defmodule Unindexed do
    @behaviour GameData.Schema
    defstruct [:item]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv, "tables/t/shop.csv"},
        key: :row,
        columns: [item: {"Item", :string}],
        indexes: [],
        references: [item: {Mob, :name}]
      }
    end
  end

  defmodule Folder do
    @behaviour GameData.Schema
    defstruct [:file, :table, :rec, :item]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv_folder, "tables/shop"},
        key: :rec,
        columns: [rec: {"Rec", :integer}, item: {"Item", :string}],
        indexes: [:file],
        references: [item: {NamedMob, :name}]
      }
    end
  end

  defmodule Named do
    @behaviour GameData.Schema
    defstruct [:file, :table, :rec, :item]

    @impl GameData.Schema
    def __schema__ do
      %{
        files: Process.get(:named_files, ["B"]),
        source: {:csv_folder, "tables/shop"},
        key: :rec,
        columns: [rec: {"Rec", :integer}, item: {"Item", :string}],
        indexes: [],
        references: []
      }
    end
  end

  defmodule NpcItemList do
    @behaviour GameData.Schema
    defstruct [:file, :table, :rec, :column00, :column01, :column02, :column03, :column04, :column05]

    @impl GameData.Schema
    def __schema__ do
      %{
        source: {:csv_folder, "tables/NPCItemList"},
        key: :rec,
        columns: [
          rec: {"Rec", :integer},
          column00: {"Column00", :string},
          column01: {"Column01", :string},
          column02: {"Column02", :string},
          column03: {"Column03", :string},
          column04: {"Column04", :string},
          column05: {"Column05", :string}
        ],
        indexes: [:file],
        references:
          for(
            field <- [:column00, :column01, :column02, :column03, :column04, :column05],
            do: {field, {GameData.ItemInfo, :inx_name}}
          )
      }
    end
  end

  defp write(dir, name, text) do
    path = Path.join([dir, "tables/t", name])
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, text)
  end

  defp valid(dir) do
    write(dir, "mob.csv", "ID,Name,Extra\n1,Rat,x\n2,Bat,y\n")
    write(dir, "drop.csv", "Mob,Rate\n1,10\n1,20\n2,5\n")
  end

  test "valid files load, a reference pulls in its target", %{tmp_dir: dir} do
    valid(dir)
    assert {:ok, tables, []} = Loader.parse(dir, [Mob, Drop], true)
    assert %{rows: %{1 => %Mob{name: "Rat"}}} = tables[Mob]
    assert [%Drop{rate: 10}, %Drop{rate: 20}] = tables[Drop].indexes.mob[1]
    assert {:ok, %{Mob => _, Drop => _}, []} = Loader.parse(dir, [Drop], true)
  end

  test "a file whose name differs in letter case is found", %{tmp_dir: dir} do
    write(dir, "MOB.CSV", "ID,Name,Extra\n1,Rat,x\n2,Bat,y\n")
    assert {:ok, %{Mob => %{rows: rows}}, []} = Loader.parse(dir, [Mob], true)
    assert map_size(rows) == 2
  end

  test "a missing column", %{tmp_dir: dir} do
    valid(dir)
    write(dir, "mob.csv", "ID\n1\n")
    assert {:error, [message]} = Loader.parse(dir, [Mob], true)
    assert message =~ "tables/t/mob.csv" and message =~ "\"Name\""
  end

  test "a wrong type", %{tmp_dir: dir} do
    valid(dir)
    write(dir, "drop.csv", "Mob,Rate\n1,10\n1,abc\n")
    assert {:error, [message]} = Loader.parse(dir, [Drop], true)
    assert message == ~s|tables/t/drop.csv row 2: column "Rate": expected an integer, got "abc"|
  end

  test "a duplicate key", %{tmp_dir: dir} do
    valid(dir)
    write(dir, "mob.csv", "ID,Name\n1,Rat\n1,Bat\n")
    assert {:error, ["tables/t/mob.csv row 2: duplicate key 1"]} = Loader.parse(dir, [Mob], true)
  end

  test "a missing file", %{tmp_dir: dir} do
    assert {:error, ["tables/t/mob.csv: file not found"]} = Loader.parse(dir, [Mob], true)
  end

  test "problems of two tables come back together", %{tmp_dir: dir} do
    write(dir, "mob.csv", "ID\n1\n")
    write(dir, "drop.csv", "Mob,Rate\n1,abc\n")
    assert {:error, [one, two]} = Loader.parse(dir, [Mob, Drop], true)
    assert one =~ "mob.csv" and two =~ "drop.csv"
  end

  test "a dangling reference is an error when strict", %{tmp_dir: dir} do
    valid(dir)
    write(dir, "drop.csv", "Mob,Rate\n1,10\n7,5\n")

    assert {:error, [message]} = Loader.parse(dir, [Drop], true)
    assert message == ~s|tables/t/drop.csv row key 2: column "Mob" refers to 7, which is not in tables/t/mob.csv|
  end

  test "a dangling reference is a warning when lenient", %{tmp_dir: dir} do
    valid(dir)
    write(dir, "drop.csv", "Mob,Rate\n1,10\n7,5\n")

    assert {:ok, tables, [warning]} = Loader.parse(dir, [Drop], false)
    assert warning =~ "tables/t/drop.csv row key 2" and warning =~ "\"Mob\"" and warning =~ "7"
    assert map_size(tables[Drop].rows) == 2
  end

  test "an SHN column of the wrong type and a missing one are both reported" do
    dir = System.fetch_env!("PINATA_TEST_DATA_DIR")
    assert {:error, [one, two]} = Loader.parse(dir, [Single], true)
    assert one =~ "SingleDataValue" and one =~ "expected a string"
    assert two =~ "\"Nope\" is missing"
  end

  describe "enum column" do
    test "a value maps to its atom", %{tmp_dir: dir} do
      write(dir, "kind.csv", "ID,Kind\n1,0\n2,1\n")
      assert {:ok, %{Kind => %{rows: rows}}, []} = Loader.parse(dir, [Kind], true)
      assert %{1 => %Kind{kind: :none}, 2 => %Kind{kind: :sword}} = rows
    end

    test "a value outside the mapping", %{tmp_dir: dir} do
      write(dir, "kind.csv", "ID,Kind\n1,0\n2,7\n")

      assert Loader.parse(dir, [Kind], true) ==
               {:error, [~s|tables/t/kind.csv row 2: column "Kind": 7 is not a value of the enum|]}
    end

    test "a cell that is no number", %{tmp_dir: dir} do
      write(dir, "kind.csv", "ID,Kind\n1,sword\n")

      assert Loader.parse(dir, [Kind], true) ==
               {:error, [~s|tables/t/kind.csv row 1: column "Kind": expected an integer, got "sword"|]}
    end
  end

  describe "reference by name" do
    defp shop(dir, rows) do
      write(dir, "mob.csv", "ID,Name\n1,Rat\n2,Bat\n3,Rat\n")
      write(dir, "shop.csv", "Item,Mob\n" <> rows)
    end

    test "resolves", %{tmp_dir: dir} do
      shop(dir, "Rat,1\nBat,2\n")
      assert {:ok, tables, []} = Loader.parse(dir, [Shop], true)
      assert {:ok, %NamedMob{id: 2}} = Loader.resolve(tables[NamedMob], {:field, :name}, "Bat")
    end

    test "the later row wins on a duplicate name", %{tmp_dir: dir} do
      shop(dir, "Rat,1\n")
      assert {:ok, tables, []} = Loader.parse(dir, [Shop], true)
      assert {:ok, %NamedMob{id: 3}} = Loader.resolve(tables[NamedMob], {:field, :name}, "Rat")
    end

    test "a different letter case does not match", %{tmp_dir: dir} do
      shop(dir, "Rat,1\n")
      assert {:ok, tables, []} = Loader.parse(dir, [Shop], true)
      assert Loader.resolve(tables[NamedMob], {:field, :name}, "rat") == :error
      assert Loader.resolve(tables[NamedMob], {:field, :name}, nil) == :error
    end

    test "a name with no row is an error when strict and a warning when lenient", %{tmp_dir: dir} do
      shop(dir, "Rat,1\nrat,2\n")
      message = ~s|tables/t/shop.csv row key 2: column "Item" refers to "rat", which is no "Name" of tables/t/mob.csv|
      assert Loader.parse(dir, [Shop], true) == {:error, [message]}
      assert {:ok, _tables, [^message]} = Loader.parse(dir, [Shop], false)
    end

    test "the target field must be indexed", %{tmp_dir: dir} do
      shop(dir, "Rat,1\n")
      assert_raise ArgumentError, ~r/:name.*not in the indexes/, fn -> Loader.parse(dir, [Unindexed], true) end
    end

    test "GameData.follow/2 by name and by key, a dangling one is :error", %{tmp_dir: dir} do
      shop(dir, "Bat,2\nCat,1\nRat,9\n")

      ExUnit.CaptureLog.capture_log(fn ->
        assert :ok = GameData.load(dir, [Shop], strict_references: false)
      end)

      rows = GameData.all(Shop)
      assert [bat, cat, rat] = rows
      assert {:ok, %NamedMob{id: 2}} = GameData.follow(bat, :item)
      assert {:ok, %NamedMob{id: 2}} = GameData.follow(bat, :mob)
      assert GameData.follow(cat, :item) == :error
      assert {:ok, %NamedMob{id: 1}} = GameData.follow(cat, :mob)
      assert {:ok, %NamedMob{id: 3}} = GameData.follow(rat, :item)
      assert GameData.follow(rat, :mob) == :error
    end
  end

  describe "folder source" do
    defp folder(dir, files) do
      write(dir, "mob.csv", "ID,Name\n1,Rat\n2,Bat\n")

      Enum.each(files, fn {name, text} ->
        path = Path.join([dir, "tables/shop", name])
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, text)
      end)
    end

    defp shop_folder(dir) do
      folder(dir, [
        {"A/Tab00.csv", "Rec,Item\n0,Rat\n1,-\n"},
        {"A/Tab01.csv", "Rec,Item\n0,Bat\n"},
        {"B.csv", "Rec,Item\n5,Bat\n"},
        {"notes.txt", "not a table"},
        {"A/deeper/Tab02.csv", "Rec,Item\n0,Nope\n"}
      ])
    end

    test "rows keyed by file, table and key, from both layouts", %{tmp_dir: dir} do
      shop_folder(dir)
      assert {:ok, tables, []} = Loader.parse(dir, [Folder], true)
      rows = tables[Folder].rows
      assert map_size(rows) == 4
      assert %Folder{file: "A", table: "Tab00", rec: 0, item: "Rat"} = rows[{"A", "Tab00", 0}]
      assert %Folder{file: "A", table: "Tab01", item: "Bat"} = rows[{"A", "Tab01", 0}]
      assert %Folder{file: "B", table: "", rec: 5, item: "Bat"} = rows[{"B", "", 5}]
    end

    test "a - cell loads as nil and is not reference-checked", %{tmp_dir: dir} do
      shop_folder(dir)
      assert {:ok, tables, []} = Loader.parse(dir, [Folder], true)
      assert %Folder{item: nil} = tables[Folder].rows[{"A", "Tab00", 1}]
    end

    test "with files only the named files are read", %{tmp_dir: dir} do
      shop_folder(dir)
      assert {:ok, tables, []} = Loader.parse(dir, [Named], true)
      assert tables[Named].rows == %{{"B", "", 5} => %Named{file: "B", table: "", rec: 5, item: "Bat"}}
    end

    test "with files a missing file is reported", %{tmp_dir: dir} do
      shop_folder(dir)
      Process.put(:named_files, ["B", "Missing"])
      assert Loader.parse(dir, [Named], true) == {:error, ["tables/shop/Missing.csv: file not found"]}
    end

    test "an index on :file keeps the rows in order", %{tmp_dir: dir} do
      shop_folder(dir)
      assert {:ok, tables, []} = Loader.parse(dir, [Folder], true)

      assert Enum.map(tables[Folder].indexes.file["A"], &{&1.table, &1.rec}) ==
               [{"Tab00", 0}, {"Tab00", 1}, {"Tab01", 0}]
    end

    test "a problem names the single file", %{tmp_dir: dir} do
      folder(dir, [{"A/Tab00.csv", "Rec,Item\n0,Rat\nx,Bat\n"}, {"B.csv", "Rec\n1\n"}])

      assert Loader.parse(dir, [Folder], true) ==
               {:error,
                [
                  ~s|tables/shop/A/Tab00.csv row 2: column "Rec": expected an integer, got "x"|,
                  ~s|tables/shop/B.csv: column "Item" is missing|
                ]}
    end

    test "a duplicate key and a dangling name name the file", %{tmp_dir: dir} do
      folder(dir, [{"A/Tab00.csv", "Rec,Item\n0,Rat\n0,Bat\n"}])
      assert Loader.parse(dir, [Folder], true) == {:error, ["tables/shop/A/Tab00.csv row 2: duplicate key 0"]}

      folder(dir, [{"A/Tab00.csv", "Rec,Item\n0,Cat\n"}])

      assert Loader.parse(dir, [Folder], true) ==
               {:error,
                [
                  ~s|tables/shop row key {"A", "Tab00", 0}: column "Item" refers to "Cat", which is no "Name" of tables/t/mob.csv|
                ]}
    end

    test "a missing folder", %{tmp_dir: dir} do
      folder(dir, [])
      assert {:error, ["tables/shop: folder not found"]} = Loader.parse(dir, [Folder], true)
    end

    test "two files with the same file and table name", %{tmp_dir: dir} do
      folder(dir, [{"B.csv", "Rec,Item\n1,Rat\n"}])

      # A case-insensitive file system (macOS, Windows) cannot hold both names; nothing to test there.
      if not File.exists?(Path.join(dir, "tables/shop/B.CSV")) do
        folder(dir, [{"B.CSV", "Rec,Item\n2,Bat\n"}])

        assert Loader.parse(dir, [Folder], true) ==
                 {:error, ["tables/shop/B.csv: same file and table as tables/shop/B.CSV"]}
      end
    end

    test "a folder without CSV", %{tmp_dir: dir} do
      folder(dir, [{"notes.txt", "x"}])
      assert {:error, ["tables/shop: no CSV file in the folder"]} = Loader.parse(dir, [Folder], true)
    end
  end

  describe "NPCItemList of the 2016 data" do
    @dangling ["ManaBurn13", "NorHpPotionProd", "NorSpPotionProd", "ActiveFeathers03_2"]

    test "loads as a folder source with references by name" do
      dir = System.fetch_env!("PINATA_TEST_DATA_DIR")
      assert {:ok, tables, warnings} = Loader.parse(dir, [NpcItemList], false)
      rows = tables[NpcItemList].rows
      assert map_size(rows) == 1985

      assert %NpcItemList{column00: "ZakarBoots", column03: "ZakarArmor", column04: nil} =
               rows[{"AdlSmithAlexia", "Tab01", 0}]

      assert Map.has_key?(rows, {"AdlLoussier", "", 0})
      assert length(warnings) == 4

      assert Enum.sort(Enum.map(warnings, &dangling_name/1)) == Enum.sort(@dangling)

      assert {:error, problems} = Loader.parse(dir, [NpcItemList], true)
      assert Enum.sort(problems) == Enum.sort(warnings)
    end
  end

  defp dangling_name(text), do: Enum.find(@dangling, &(text =~ inspect(&1)))
end
