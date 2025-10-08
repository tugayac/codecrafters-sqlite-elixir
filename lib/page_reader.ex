defmodule PageReader do
  @moduledoc """
  Module for reading and interpreting pages of a SQLite database file.

  Pages in a SQLite database file can be of different types, such as interior pages and leaf pages,
  which are part of the B-tree structure used to store tables and indexes.

  This module acts as a general interface for reading pages, while specific implementations
  for different page types (like leaf pages) can be found in their respective modules.
  """

  import Helpers

  alias Parser.CreateIndex
  alias Parser.CreateTable
  alias Parser.Select

  @doc """
  Load the sqlite schema and the database header, which are located on page 1.
  """
  def load_sqlite_schema_table(database_file, opts \\ [])

  def load_sqlite_schema_table(database_file_path, opts) when is_binary(database_file_path) do
    file = load_sqlite_file(database_file_path)

    SQLiteSchemaReader.load_page(file, opts)
  end

  def load_sqlite_schema_table(database_file, opts),
    do: SQLiteSchemaReader.load_page(database_file, opts)

  @doc """
  Loads the specific table that matches the given `table_name`.
  """
  def load_table(database_file_path, table_name, opts \\ []) do
    file = load_sqlite_file(database_file_path)

    sqlite_schema_select_stmt =
      "SELECT type, tbl_name, rootpage, sql FROM sqlite_schema WHERE tbl_name = '#{table_name}';"

    {:ok, select_stmt} = Parser.parse(sqlite_schema_select_stmt)
    sqlite_schema_opts = [select: select_stmt]

    case load_sqlite_schema_table(file, sqlite_schema_opts) do
      %{rows: [{_, ^table_name, <<root_page_number>>, create_table_sql}]} = sqlite_schema_table ->
        {:ok, %CreateTable{table_name: ^table_name, columns: table_columns}} =
          Parser.parse(create_table_sql)

        opts =
          Keyword.merge(opts,
            database_file: file,
            page_size: sqlite_schema_table.metadata.page_size,
            table_columns: table_columns
          )

        load_table_page(database_file_path, root_page_number, opts)

      %{rows: rows} = sqlite_schema_table ->
        [
          {"table", ^table_name, table_root_page_number, create_table_sql},
          {"index", ^table_name, index_root_page_number, create_index_sql}
        ] = rows

        table_root_page_number = :binary.decode_unsigned(table_root_page_number)
        index_root_page_number = :binary.decode_unsigned(index_root_page_number)

        {:ok,
         %CreateIndex{index_name: index_name, table_name: ^table_name, columns: [index_column]}} =
          Parser.parse(create_index_sql)

        select_stmt = Keyword.fetch!(opts, :select)
        {:ok, index} = maybe_use_index(select_stmt, index_column)
        index = Index.set_index_name(index, index_name)

        index_page_opts =
          Keyword.merge(opts,
            database_file: file,
            page_size: sqlite_schema_table.metadata.page_size,
            index: index
          )

        %Index{} =
          index = load_index_page(database_file_path, index_root_page_number, index_page_opts)

        {:ok, %CreateTable{table_name: ^table_name, columns: table_columns}} =
          Parser.parse(create_table_sql)

        table_opts =
          Keyword.merge(opts,
            database_file: file,
            page_size: sqlite_schema_table.metadata.page_size,
            table_columns: table_columns,
            index: index
          )

        load_table_page(database_file_path, table_root_page_number, table_opts)
    end
  end

  defp maybe_use_index(
         %Select{where: {:equal, {:column_name, column_name}, {:string, search_key}}},
         index_column
       )
       when column_name == index_column do
    index =
      Index.new()
      |> Index.set_target_column(column_name)
      |> Index.set_search_key(search_key)

    {:ok, index}
  end

  defp maybe_use_index(_, _), do: {:ok, nil}

  defp load_index_page(database_file_path, page_number, opts) do
    file = Keyword.get_lazy(opts, :database_file, fn -> load_sqlite_file(database_file_path) end)
    {index, opts} = Keyword.pop!(opts, :index)

    opts = Keyword.merge(opts, page_number: page_number)

    IndexPageReader.load_page(file, index, opts)
  end

  defp load_table_page(database_file_path, page_number, opts) do
    file = Keyword.get_lazy(opts, :database_file, fn -> load_sqlite_file(database_file_path) end)
    page_size = Keyword.fetch!(opts, :page_size)
    {table_columns, opts} = Keyword.pop!(opts, :table_columns)

    opts = Keyword.merge(opts, page_number: page_number)

    table =
      Table.new()
      |> Table.set_page_size(page_size)
      |> Table.set_table_columns(table_columns)

    table =
      case get_page_type(file, page_number, page_size) do
        0x0D ->
          LeafTablePageReader.load_page(file, table, opts)

        0x05 ->
          InteriorTablePageReader.load_page(file, table, opts)
      end

    Table.sort_rows(table)
  end

  defp load_sqlite_file(database_file_path), do: File.open!(database_file_path, [:read, :binary])
end
