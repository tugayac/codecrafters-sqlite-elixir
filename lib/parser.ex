defmodule Parser do
  @moduledoc """
  A tiny parser for
  ```
  SELECT COUNT(*) FROM <table_name> [;]
  ```
  statements.

  Currently only returns which table to get the counts from.
  """

  defmodule Select do
    defstruct [:columns, :from, :where]
  end

  defmodule CreateTable do
    defstruct [:table_name, :columns]
  end

  defmodule CreateIndex do
    defstruct [:index_name, :table_name, :columns]
  end

  def parse(sql) when is_binary(sql) do
    tokens = Lexer.tokenize(sql)

    with {:ok, select, rest} <- parse_statement(tokens),
         {:ok, select, rest} <- parse_where_clause(rest, select),
         :ok <- expect_eof_or_semicolon(rest) do
      {:ok, select}
    end
  end

  defp parse_statement([{:keyword, :select}, {:keyword, :count_all} | rest]) do
    with {:ok, table_name, rest} <- parse_table_name(rest) do
      {:ok, %Select{columns: [:count_all], from: table_name}, rest}
    end
  end

  defp parse_statement([{:keyword, :select} | rest]) do
    with {:ok, columns, rest} <- parse_select_columns(rest),
         {:ok, table_name, rest} <- parse_table_name(rest) do
      {:ok, %Select{columns: columns, from: table_name}, rest}
    end
  end

  defp parse_statement([{:keyword, :create_table} | _] = tokens) do
    {:ok, table_name, rest} = parse_table_name(tokens)
    {columns, rest} = parse_create_table_columns(rest, [])

    {:ok, %CreateTable{table_name: table_name, columns: columns}, rest}
  end

  defp parse_statement([{:keyword, :create_index}, {:index_name, index_name} | _] = tokens) do
    {:ok, table_name, rest} = parse_table_name(tokens)
    {columns, rest} = parse_create_index_columns(rest, [])

    {:ok, %CreateIndex{index_name: index_name, table_name: table_name, columns: columns}, rest}
  end

  defp parse_where_clause([{:keyword, :where} | rest], select) do
    [column, :equal, string_literal | rest] = rest

    select = %Select{
      select
      | where: {:equal, column, string_literal}
    }

    {:ok, select, rest}
  end

  defp parse_where_clause(rest, select), do: {:ok, select, rest}

  defp parse_select_columns(tokens) do
    Enum.reduce_while(tokens, {[], tokens}, fn
      _, {columns, [{:column_name, column_name} | rest]} ->
        {:cont, {[column_name | columns], rest}}

      _, {columns, rest} ->
        {:halt, {:ok, Enum.reverse(columns), rest}}
    end)
  end

  defp parse_table_name([{:keyword, :create_table}, {:table_name, table_name} | rest]) do
    table_name = String.replace(table_name, ~s("), "")

    {:ok, table_name, rest}
  end

  defp parse_table_name([
         {:keyword, :create_index},
         {:index_name, _},
         {:keyword, :on},
         {:table_name, table_name} | rest
       ]) do
    {:ok, table_name, rest}
  end

  defp parse_table_name([{:keyword, :from}, {:table_name, table_name} | rest]),
    do: {:ok, table_name, rest}

  defp parse_create_table_columns([:open_paren | tokens], []),
    do: parse_create_table_columns(tokens, [])

  defp parse_create_table_columns([{:column, column_name, column_type} | rest], columns),
    do: parse_create_table_columns(rest, [{column_name, column_type} | columns])

  defp parse_create_table_columns([:close_paren | rest], columns),
    do: {Enum.reverse(columns), rest}

  defp parse_create_index_columns([:open_paren | tokens], []),
    do: parse_create_index_columns(tokens, [])

  defp parse_create_index_columns([{:column_name, column_name} | rest], columns),
    do: parse_create_index_columns(rest, [column_name | columns])

  defp parse_create_index_columns([:close_paren | rest], columns),
    do: {Enum.reverse(columns), rest}

  defp expect_eof_or_semicolon([:eof]), do: :ok
  defp expect_eof_or_semicolon([:semicolon, :eof]), do: :ok
end
