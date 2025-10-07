defmodule Lexer do
  @moduledoc """
  A tiny lexer for SQL statements. It can currently parse SQL statements of the following form:
  ```
  SELECT COUNT(*) FROM <table_name> [;]

  SELECT <column_name> FROM <table_name> WHERE <column_name> = <string_literal> [;]

  CREATE TABLE <table_name>
  (
        <column_name> <column_type> primary key autoincrement,
        <column_name> <column_type>,
        <column_name> <column_type>
  ) [;]

  CREATE INDEX idx_companies_country
        on companies (country) [;]
  ```

  EBNF grammar:
  ```
  statement      ::= ( "SELECT" | "select" ) , ( ( ( "COUNT" | "count" ) , "(*)" ) | column_name ) , FROM , table_name [ "WHERE" , column_name , "=" , string_literal ] [;]
                   | "CREATE" , "TABLE" , table_name , "(" column_def { "," column_def } ")" [;]
                   | "CREATE" , "INDEX" , index_name , "ON" , table_name , "(" column_name ")" [;]
  table_name     ::= letter , { letter | digit | "_" }
  index_name     ::= letter , { letter | digit | "_" }
  column_name    ::= letter , { letter | digit | "_" }
  column_def     ::= column_name , column_type , [ "primary" "key" "autoincrement" ]
                   | column_name , column_type
  string_literal ::= "'" , { letter | digit | " " } , "'"
  ```
  letter         ::= "A" | ... | "Z" | "a" | ... | "z"
  digit          ::= "0" | ... | "9"
  """

  def tokenize(input) when is_binary(input) do
    input
    |> cleanup()
    |> do_tokenize([], [])
    |> Enum.reverse()
  end

  defp cleanup(input) do
    input
    |> String.replace("\n", " ")
    |> String.replace("\t", "")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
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
       when whitespace in [?\s, ?\t, ?\r, ?\n] do
    do_tokenize(rest, acc, state)
  end

  defp do_tokenize(<<special_char, rest::binary>>, acc, state)
       when special_char in [?,] do
    do_tokenize(rest, acc, state)
  end

  defp do_tokenize("CREATE TABLE " <> rest, acc, state) do
    do_tokenize(rest, [{:keyword, :create_table} | acc], state)
  end

  defp do_tokenize("CREATE INDEX " <> rest, acc, state) do
    do_tokenize(rest, [{:keyword, :create_index} | acc], [:index | state])
  end

  defp do_tokenize(<<select::binary-size(6), rest::binary>>, acc, state)
       when select in ["select", "SELECT"] do
    do_tokenize(rest, [{:keyword, :select} | acc], [:in_select | state])
  end

  defp do_tokenize(<<count::binary-size(8), rest::binary>>, acc, state)
       when count in ["count(*)", "COUNT(*)"] do
    do_tokenize(rest, [{:keyword, :count_all} | acc], state)
  end

  defp do_tokenize(<<from::binary-size(4), rest::binary>>, acc, state)
       when from in ["from", "FROM"] do
    new_state =
      case state do
        [:in_select | rest] -> rest
        _ -> state
      end

    do_tokenize(rest, [{:keyword, :from} | acc], new_state)
  end

  defp do_tokenize(<<where::binary-size(5), rest::binary>>, acc, state)
       when where in ["where", "WHERE"] do
    do_tokenize(rest, [{:keyword, :where} | acc], [:in_where | state])
  end

  defp do_tokenize("id integer primary key autoincrement" <> rest, acc, [:in_paren | _] = state) do
    do_tokenize(rest, [{:column, "id", "integer primary key"} | acc], state)
  end

  defp do_tokenize("id integer primary key" <> rest, acc, [:in_paren | _] = state) do
    do_tokenize(rest, [{:column, "id", "integer primary key"} | acc], state)
  end

  defp do_tokenize(string, acc, [:in_select | _] = state) do
    {column_name, rest} = take_while_identifier(string, [?\s, ?,])

    do_tokenize(rest, [{:column_name, column_name} | acc], state)
  end

  # Assumes only equality checks, for a single column
  defp do_tokenize(string, acc, [:in_where | _] = state) do
    {column_name, rest} = take_while_identifier(string, ?\s)
    <<" = '", rest::binary>> = rest
    {string_literal, <<"'", rest::binary>>} = take_while_identifier(rest, ?')

    do_tokenize(
      rest,
      [{:string, string_literal}, :equal, {:column_name, column_name} | acc],
      state
    )
  end

  defp do_tokenize("on " <> rest, acc, [:index | _] = state) do
    {table_name, rest} = take_while_identifier(rest, [?\s])

    do_tokenize(rest, [{:table_name, table_name}, {:keyword, :on} | acc], state)
  end

  defp do_tokenize(string, acc, [:index | _] = state) do
    {index_name, rest} = take_while_identifier(string, ?\s)

    do_tokenize(rest, [{:index_name, index_name} | acc], state)
  end

  defp do_tokenize(string, acc, [:in_paren, :index | _] = state) do
    {column_name, rest} = take_while_identifier(string, [?\s, ?)])

    do_tokenize(rest, [{:column_name, column_name} | acc], state)
  end

  defp do_tokenize(string, acc, [:in_paren | _] = state) do
    {column_name, " " <> rest} = take_while_identifier(string, [?\s, ?\n, ?,])
    {column_type, rest} = take_while_identifier(rest, [?\n, ?,, ?)])

    column_type = String.trim(column_type)

    do_tokenize(rest, [{:column, column_name, column_type} | acc], state)
  end

  defp do_tokenize(string, acc, state) do
    {table_name, rest} = take_while_identifier(string, [?\n, ?\s, ?;])

    case rest do
      <<" ", next::binary-size(4), rest::binary>> when next in ["from", "FROM"] ->
        # If it's before FROM, it's a column name
        do_tokenize(next <> rest, [{:column_name, table_name} | acc], state)

      _ ->
        # Otherwise, it's a table name
        do_tokenize(rest, [{:table_name, table_name} | acc], state)
    end
  end

  defp take_while_identifier(identifier, terminator_char) when is_integer(terminator_char) do
    take_while_identifier(identifier, [terminator_char])
  end

  defp take_while_identifier(identifier, terminator_chars) do
    identifier
    |> String.split("", trim: true)
    |> Enum.reduce_while({<<>>, identifier}, fn
      _, {acc, <<c, rest::binary>>} when c in ?A..?Z or c in ?a..?z or c in ?0..?9 or c == ?_ ->
        {:cont, {<<acc::binary, c>>, rest}}

      _, {acc, <<c, rest::binary>> = string} ->
        if c in terminator_chars do
          {:halt, {acc, string}}
        else
          {:cont, {<<acc::binary, c>>, rest}}
        end
    end)
  end
end
