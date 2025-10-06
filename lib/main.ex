defmodule CLI do
  @moduledoc false

  alias Parser.CreateTable
  alias Parser.Select

  alias SQLiteSchemaReader.SQLiteSchema
  alias InteriorPageReader.InteriorPage
  alias LeafPageReader.LeafPage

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

    %SQLiteSchema{} = sqlite_schema = PageReader.load_sqlite_schema_page(database_file_path)

    IO.puts("database page size: #{sqlite_schema.database_header.page_size}")
    IO.puts("number of tables: #{sqlite_schema.table.num_cells_in_page}")
  end

  # Print a list of all the tables in the DB file.
  defp command(".tables", opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)

    %SQLiteSchema{} = sqlite_schema = PageReader.load_sqlite_schema_page(database_file_path)

    Enum.each(sqlite_schema.table.cells, fn
      %{cell_payload: %{record_payload: record_payload}}
      when elem(record_payload, 0) == "table" ->
        IO.write("#{elem(record_payload, 2)} ")

      _ ->
        :noop
    end)
  end

  # Execute a given SQL command.
  defp command(sql, opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)

    case Parser.parse(sql) do
      {:ok, %Select{columns: [:count_all], from: table_name}} ->
        table = PageReader.load_table(database_file_path, table_name)

        IO.puts(row_count(table))

      {:ok, %Select{columns: select_columns, from: table_name, where: where_clause}} ->
        %SQLiteSchema{table: sqlite_schema_table} =
          PageReader.load_sqlite_schema_page(database_file_path)

        create_table_sql =
          Enum.find_value(sqlite_schema_table.cells, fn cell ->
            case cell.cell_payload.record_payload do
              {"table", _, ^table_name, _, create_table_sql} -> create_table_sql
              _ -> false
            end
          end)

        {:ok, %CreateTable{table_name: ^table_name, columns: all_columns}} =
          Parser.parse(create_table_sql)

        col_indices =
          select_columns
          |> Stream.map(fn selected_column ->
            Enum.find_index(all_columns, fn
              {^selected_column, _col_type} -> true
              _ -> false
            end)
          end)

        # Note: If `id` (i.e. the rowid) is one of the selected columns, no value is currently
        # returned. That's because SQLite treats the rowid in a "special" way: If the first column
        # is the rowid, then the serial type of that column is 0, which means "NULL". However, that
        # value is not stored in the cell payload. Instead, it has to be grabbed from the cell
        # header, which isn't implemented yet!

        where_opts =
          case where_clause do
            {:equal, {:column_name, column_name}, _} ->
              col_index = Enum.find_index(all_columns, fn {name, _} -> name == column_name end)

              %{clause: where_clause, col_index: col_index}

            nil ->
              nil
          end

        database_file_path
        |> PageReader.load_table(table_name, where: where_opts)
        |> then(& &1.cells)
        |> Stream.map(& &1.cell_payload.record_payload)
        |> Stream.map(fn row ->
          col_indices
          |> Stream.map(fn col_index -> elem(row, col_index) end)
          |> Enum.intersperse("|")
        end)
        |> Enum.each(&IO.puts/1)
    end
  end

  defp row_count(%LeafPage{num_cells_in_page: num_cells}), do: num_cells

  defp row_count(%InteriorPage{children: children}) do
    children
    |> Enum.map(&row_count/1)
    |> Enum.sum()
  end
end
