defmodule Lexer do
  @moduledoc """
  A tiny lexer for
  ```
  SELECT COUNT(*) FROM <table_name> [;]
  ```
  statements

  EBNF grammar:
  ```
  statement     ::= SELECT COUNT "(*)" FROM table_name [;]
  table_name    ::= letter , { letter | digit | "_" }
  ```
  letter        ::= "A" | ... | "Z" | "a" | ... | "z"
  digit         ::= "0" | ... | "9"
  """

  def tokenize(input) when is_binary(input) do
    input
    |> do_tokenize([])
    |> Enum.reverse()
  end

  defp do_tokenize(<<>>, acc), do: [:eof | acc]

  defp do_tokenize(<<?;, rest::binary>>, acc), do: do_tokenize(rest, [:semicolon | acc])

  defp do_tokenize(<<whitespace, rest::binary>>, acc) when whitespace in [?\s, ?\t, ?\r, ?\n] do
    do_tokenize(rest, acc)
  end

  defp do_tokenize("SELECT" <> rest, acc) do
    do_tokenize(rest, [{:keyword, :select} | acc])
  end

  defp do_tokenize("select" <> rest, acc) do
    do_tokenize("SELECT" <> rest, acc)
  end

  defp do_tokenize("COUNT(*)" <> rest, acc) do
    do_tokenize(rest, [{:keyword, :count_all} | acc])
  end

  defp do_tokenize("count(*)" <> rest, acc) do
    do_tokenize("COUNT(*)" <> rest, acc)
  end

  defp do_tokenize("FROM" <> rest, acc) do
    do_tokenize(rest, [{:keyword, :from} | acc])
  end

  defp do_tokenize("from" <> rest, acc) do
    do_tokenize("FROM" <> rest, acc)
  end

  defp do_tokenize(string, acc) do
    {table_name, rest} = take_while_table_name(string, "")

    do_tokenize(rest, [{:table_name, table_name} | acc])
  end

  defp take_while_table_name(<<c, rest::binary>>, acc)
       when c in ?A..?Z or c in ?a..?z or c in ?0..?9 or c == ?_ do
    take_while_table_name(rest, <<acc::binary, c>>)
  end

  defp take_while_table_name(rest, acc), do: {acc, rest}
end
