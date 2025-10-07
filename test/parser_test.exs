defmodule ParserTest do
  use ExUnit.Case

  alias Parser.CreateIndex
  alias Parser.CreateTable
  alias Parser.Select

  describe "table row counts" do
    test "parses SELECT COUNT(*) FROM table_name;" do
      assert {:ok, %Select{columns: [:count_all], from: "table_name"}} ==
               Parser.parse("SELECT COUNT(*) FROM table_name;")
    end

    test "parses select count(*) from table_name;" do
      assert {:ok, %Select{columns: [:count_all], from: "table_name"}} ==
               Parser.parse("select count(*) from table_name;")
    end
  end

  describe "single select column" do
    test "parses SELECT name FROM apples;" do
      assert {:ok, %Select{columns: ["name"], from: "apples"}} ==
               Parser.parse("SELECT name FROM apples;")
    end

    test "parses select age from users;" do
      assert {:ok, %Select{columns: ["age"], from: "users"}} ==
               Parser.parse("select age from users;")
    end
  end

  describe "multi select columns" do
    test "parses SELECT name, color FROM apples;" do
      assert {:ok, %Select{columns: ["name", "color"], from: "apples"}} ==
               Parser.parse("SELECT name, color FROM apples;")
    end

    test "parses select age, name from users;" do
      assert {:ok, %Select{columns: ["age", "name"], from: "users"}} ==
               Parser.parse("select age, name from users;")
    end
  end

  describe "multi select with where clause" do
    test "parses SELECT name, color FROM apples WHERE color = 'red';" do
      expected_ast = %Select{
        columns: ["name", "color"],
        from: "apples",
        where: {:equal, {:column_name, "color"}, {:string, "red"}}
      }

      assert {:ok, ^expected_ast} =
               Parser.parse("SELECT name, color FROM apples WHERE color = 'red';")
    end
  end

  describe "create table" do
    test "CREATE TABLE apples\n(\n\tid integer primary key autoincrement,\n\tname text not null,\n\tcolor text\n)" do
      expected_ast = %CreateTable{
        table_name: "apples",
        columns: [{"id", "integer primary key"}, {"name", "text not null"}, {"color", "text"}]
      }

      assert {:ok, ^expected_ast} =
               Parser.parse(
                 "CREATE TABLE apples\n(\n\tid integer primary key autoincrement,\n\tname text not null,\n\tcolor text\n)"
               )
    end
  end

  describe "create index" do
    test "CREATE INDEX idx_companies_country\n\ton companies (country)" do
      expected_ast = %CreateIndex{
        index_name: "idx_companies_country",
        table_name: "companies",
        columns: ["country"]
      }

      assert {:ok, ^expected_ast} =
               Parser.parse("CREATE INDEX idx_companies_country\n\ton companies (country)")
    end
  end
end
