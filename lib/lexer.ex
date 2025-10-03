defmodule Lexer do
  @moduledoc """
  A tiny lexer for SQL statements. It can currently parse SQL statements of the following form:
  ```
  SELECT COUNT(*) FROM <table_name> [;]

  SELECT <column_name> FROM <table_name> [;]

  CREATE TABLE <table_name>
  (
        <column_name> <column_type> primary key autoincrement,
        <column_name> <column_type>,
        <column_name> <column_type>
  ) [;]
  ```
  EBNF grammar:
  ```
  statement     ::= ( "SELECT" | "select" ) , ( ( ( "COUNT" | "count" ) , "(*)" ) | column_name ) , FROM , table_name
                  | "CREATE" , "TABLE" , table_name , "(" column_def { "," column_def } ")"
                  | [;]
  table_name    ::= letter , { letter | digit | "_" }
  column_name   ::= letter , { letter | digit | "_" }
  column_def    ::= column_name , column_type , [ "primary" "key" "autoincrement" ]
                  | column_name , column_type
  ```
  letter        ::= "A" | ... | "Z" | "a" | ... | "z"
  digit         ::= "0" | ... | "9"
  """

  def tokenize(input) when is_binary(input) do
    input
    |> do_tokenize([], [])
    |> Enum.reverse()
  end

  defp do_tokenize(<<>>, acc, _state), do: [:eof | acc]

  defp do_tokenize(<<?;, rest::binary>>, acc, state),
    do: do_tokenize(rest, [:semicolon | acc], state)

  defp do_tokenize(<<?(, rest::binary>>, acc, state) do
    do_tokenize(rest, [:open_paren | acc], [:in_paren | state])
  end

  defp do_tokenize(<<?), rest::binary>>, acc, [:in_paren | state]) do
    do_tokenize(rest, [:close_paren | acc], state)
  end

  defp do_tokenize(<<whitespace, rest::binary>>, acc, state)
       when whitespace in [?\s, ?\t, ?\r, ?\n, ?,] do
    do_tokenize(rest, acc, state)
  end

  defp do_tokenize("CREATE TABLE " <> rest, acc, state) do
    do_tokenize(rest, [{:keyword, :create_table} | acc], state)
  end

  defp do_tokenize("SELECT" <> rest, acc, state) do
    do_tokenize(rest, [{:keyword, :select} | acc], state)
  end

  defp do_tokenize("select" <> rest, acc, state) do
    do_tokenize("SELECT" <> rest, acc, state)
  end

  defp do_tokenize("COUNT(*)" <> rest, acc, state) do
    do_tokenize(rest, [{:keyword, :count_all} | acc], state)
  end

  defp do_tokenize("count(*)" <> rest, acc, state) do
    do_tokenize("COUNT(*)" <> rest, acc, state)
  end

  defp do_tokenize("FROM" <> rest, acc, state) do
    do_tokenize(rest, [{:keyword, :from} | acc], state)
  end

  defp do_tokenize("from" <> rest, acc, state) do
    do_tokenize("FROM" <> rest, acc, state)
  end

  defp do_tokenize("id integer primary key" <> rest, acc, [:in_paren | _] = state) do
    do_tokenize(rest, [{:column, "id", "integer"} | acc], state)
  end

  defp do_tokenize("id integer primary key autoincrement" <> rest, acc, [:in_paren | _] = state) do
    do_tokenize(rest, [{:column, "id", "integer"} | acc], state)
  end

  defp do_tokenize(string, acc, [:in_paren | _] = state) do
    {column_name, " " <> rest} = take_while_identifier(string, "")
    {column_type, rest} = take_while_identifier(rest, "")

    do_tokenize(rest, [{:column, column_name, column_type} | acc], state)
  end

  defp do_tokenize(string, acc, state) do
    {table_name, rest} = take_while_identifier(string, "")

    case rest do
      <<" ", next::binary-size(4), rest::binary>> when next in ["from", "FROM"] ->
        # If it's before FROM, it's a column name
        do_tokenize(next <> rest, [{:column_name, table_name} | acc], state)

      _ ->
        # Otherwise, it's a table name
        do_tokenize(rest, [{:table_name, table_name} | acc], state)
    end
  end

  defp take_while_identifier(<<c, rest::binary>>, acc)
       when c in ?A..?Z or c in ?a..?z or c in ?0..?9 or c == ?_ do
    take_while_identifier(rest, <<acc::binary, c>>)
  end

  defp take_while_identifier(rest, acc), do: {acc, rest}
end
