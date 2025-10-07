defmodule PageReader do
  @moduledoc """
  Module for reading and interpreting pages of a SQLite database file.

  Pages in a SQLite database file can be of different types, such as interior pages and leaf pages,
  which are part of the B-tree structure used to store tables and indexes.

  This module acts as a general interface for reading pages, while specific implementations
  for different page types (like leaf pages) can be found in their respective modules.
  """

  import Helpers

  alias Parser.CreateTable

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
      "SELECT tbl_name, rootpage, sql FROM sqlite_schema WHERE tbl_name = '#{table_name}';"

    {:ok, select_stmt} = Parser.parse(sqlite_schema_select_stmt)
    sqlite_schema_opts = [select: select_stmt]

    %{rows: [{^table_name, <<root_page_number>>, create_table_sql}]} =
      sqlite_schema_table =
      load_sqlite_schema_table(file, sqlite_schema_opts)

    {:ok, %CreateTable{table_name: ^table_name, columns: table_columns}} =
      Parser.parse(create_table_sql)

    opts =
      Keyword.merge(opts,
        database_file: file,
        page_size: sqlite_schema_table.metadata.page_size,
        table_columns: table_columns
      )

    load_page(database_file_path, root_page_number, opts)
  end

  @doc """
  Loads the given page number.

  For page numbers greater than 1, also loads the sqlite schema page and database header.
  """
  def load_page(database_file_path, 1, _opts) do
    load_sqlite_schema_table(database_file_path)
  end

  def load_page(database_file_path, page_number, opts) do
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
