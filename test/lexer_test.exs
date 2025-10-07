defmodule LexerTest do
  use ExUnit.Case

  describe "table row counts" do
    test "SELECT COUNT(*) FROM table_name;" do
      expected_tokens = [
        {:keyword, :select},
        {:keyword, :count_all},
        {:keyword, :from},
        {:table_name, "table_name"},
        :semicolon,
        :eof
      ]

      assert expected_tokens == Lexer.tokenize("SELECT COUNT(*) FROM table_name;")
    end

    test "select count(*) from table_name;" do
      expected_tokens = [
        {:keyword, :select},
        {:keyword, :count_all},
        {:keyword, :from},
        {:table_name, "table_name"},
        :semicolon,
        :eof
      ]

      assert expected_tokens == Lexer.tokenize("select count(*) from table_name;")
    end
  end

  describe "single select column" do
    test "SELECT name FROM apples;" do
      expected_tokens = [
        {:keyword, :select},
        {:column_name, "name"},
        {:keyword, :from},
        {:table_name, "apples"},
        :semicolon,
        :eof
      ]

      assert expected_tokens == Lexer.tokenize("SELECT name FROM apples;")
    end

    test "select age from users;" do
      expected_tokens = [
        {:keyword, :select},
        {:column_name, "age"},
        {:keyword, :from},
        {:table_name, "users"},
        :semicolon,
        :eof
      ]

      assert expected_tokens == Lexer.tokenize("select age from users;")
    end
  end

  describe "multi select columns" do
    test "SELECT name, color FROM apples;" do
      expected_tokens = [
        {:keyword, :select},
        {:column_name, "name"},
        {:column_name, "color"},
        {:keyword, :from},
        {:table_name, "apples"},
        :semicolon,
        :eof
      ]

      assert expected_tokens == Lexer.tokenize("SELECT name, color FROM apples;")
    end
  end

  describe "multi select with where clause" do
    test "SELECT name, color FROM apples WHERE color = 'red';" do
      expected_tokens = [
        {:keyword, :select},
        {:column_name, "name"},
        {:column_name, "color"},
        {:keyword, :from},
        {:table_name, "apples"},
        {:keyword, :where},
        {:column_name, "color"},
        :equal,
        {:string, "red"},
        :semicolon,
        :eof
      ]

      assert expected_tokens ==
               Lexer.tokenize("SELECT name, color FROM apples WHERE color = 'red';")
    end
  end

  describe "create table" do
    test "CREATE TABLE apples\n(\n\tid integer primary key autoincrement,\n\tname text not null,\n\tcolor text\n)" do
      expected_tokens = [
        {:keyword, :create_table},
        {:table_name, "apples"},
        :open_paren,
        {:column, "id", "integer primary key"},
        {:column, "name", "text not null"},
        {:column, "color", "text"},
        :close_paren,
        :eof
      ]

      assert expected_tokens ==
               Lexer.tokenize(
                 "CREATE TABLE apples\n(\n\tid integer primary key autoincrement,\n\tname text not null,\n\tcolor text\n)"
               )
    end
  end

  describe "create index" do
    test "CREATE INDEX idx_companies_country\n\ton companies (country)" do
      expected_tokens = [
        {:keyword, :create_index},
        {:index_name, "idx_companies_country"},
        {:keyword, :on},
        {:table_name, "companies"},
        :open_paren,
        {:column_name, "country"},
        :close_paren,
        :eof
      ]

      assert expected_tokens ==
               Lexer.tokenize("CREATE INDEX idx_companies_country\n\ton companies (country)")
    end
  end
end
