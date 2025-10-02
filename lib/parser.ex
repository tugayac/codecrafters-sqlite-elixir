defmodule Parser do
  @moduledoc """
  A tiny parser for
  ```
  SELECT COUNT(*) FROM <table_name> [;]
  ```
  statements.

  Currently only returns which table to get the counts from.
  """

  def parse(sql) when is_binary(sql) do
    tokens = Lexer.tokenize(sql)

    with {:ok, table_name, rest} <- parse_select_statement(tokens),
         :ok <- expect_eof_or_semicolon(rest) do
      {:ok, table_name}
    end
  end

  defp parse_select_statement([{:keyword, :select}, {:keyword, :count_all} | rest]) do
    with {:ok, table_name, rest} <- parse_table_name(rest) do
      {:ok, table_name, rest}
    end
  end

  defp parse_table_name([{:keyword, :from}, {:table_name, table_name} | rest]),
    do: {:ok, table_name, rest}

  defp expect_eof_or_semicolon([:eof]), do: :ok
  defp expect_eof_or_semicolon([:semicolon, :eof]), do: :ok
end
