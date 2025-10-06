defmodule CLI do
  @moduledoc false

  alias Parser.Select

  # Super useful website for grokking the SQLite file format:
  # https://www.sqlite.org/fileformat.html
  def main(args) do
    case args do
      [database_file_path, command] ->
        command(command, database_file_path: database_file_path)

      _ ->
        IO.puts("Usage: your_program <database_file> <command>")
    end
  end

  # Print DB information.
  defp command(".dbinfo", opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)

    {:ok, select_stmt} = Parser.parse("SELECT COUNT(*) FROM sqlite_schema;")
    opts = [select: select_stmt]

    %Table{} = table = PageReader.load_sqlite_schema_table(database_file_path, opts)

    IO.puts("database page size: #{table.metadata.page_size}")
    IO.puts("number of tables: #{table.metadata.num_rows}")
  end

  # Print a list of all the tables in the DB file.
  defp command(".tables", opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)

    {:ok, select_stmt} = Parser.parse("SELECT tbl_name FROM sqlite_schema;")
    opts = [select: select_stmt]

    %Table{} = table = PageReader.load_sqlite_schema_table(database_file_path, opts)

    Enum.each(table.rows, &IO.write("#{&1} "))
  end

  # Execute a given SQL command.
  defp command(sql, opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)

    case Parser.parse(sql) do
      {:ok, %Select{columns: [:count_all], from: table_name}} ->
        table = PageReader.load_table(database_file_path, table_name)

        IO.puts(table.metadata.num_rows)

      {:ok, %Select{from: table_name} = select} ->
        database_file_path
        |> PageReader.load_table(table_name, select: select)
        |> then(& &1.rows)
        |> Stream.map(fn
          row when is_tuple(row) ->
            row
            |> Tuple.to_list()
            |> Stream.map(&to_string/1)
            |> Enum.intersperse("|")

          value ->
            to_string(value)
        end)
        |> Enum.each(&IO.puts/1)
    end
  end
end
