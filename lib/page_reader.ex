defmodule PageReader do
  @moduledoc """
  Module for reading and interpreting pages of a SQLite database file.

  Pages in a SQLite database file can be of different types, such as interior pages and leaf pages,
  which are part of the B-tree structure used to store tables and indexes.

  This module acts as a general interface for reading pages, while specific implementations
  for different page types (like leaf pages) can be found in their respective modules.
  """

  import Helpers

  @doc """
  Load the sqlite schema and the database header, which are located on page 1.
  """
  def load_sqlite_schema_page(database_file_path) when is_binary(database_file_path) do
    file = load_sqlite_file(database_file_path)

    SQLiteSchemaReader.load_page(file)
  end

  def load_sqlite_schema_page(database_file),
    do: SQLiteSchemaReader.load_page(database_file)

  @doc """
  Loads the specific table that matches the given `table_name`.
  """
  def load_table(database_file_path, table_name, opts \\ []) do
    file = load_sqlite_file(database_file_path)
    sqlite_schema = load_sqlite_schema_page(file)
    page_size = sqlite_schema.database_header.page_size

    root_page_number = get_rootpage_for_table(sqlite_schema, table_name)

    opts = Keyword.merge(opts, database_file: file, page_size: page_size)
    load_page(database_file_path, root_page_number, opts)
  end

  @doc """
  Loads the given page number.

  For page numbers greater than 1, also loads the sqlite schema page and database header.
  """
  def load_page(database_file_path, 1, _opts) do
    load_sqlite_schema_page(database_file_path)
  end

  def load_page(database_file_path, page_number, opts) do
    file = Keyword.get_lazy(opts, :database_file, fn -> load_sqlite_file(database_file_path) end)
    page_size = Keyword.fetch!(opts, :page_size)

    opts = Keyword.merge(opts, page_number: page_number)

    case get_page_type(file, page_number, page_size) do
      0x0D ->
        LeafPageReader.load_page(file, page_size, opts)

      0x05 ->
        InteriorPageReader.load_page(file, page_size, opts)
    end
  end

  defp load_sqlite_file(database_file_path), do: File.open!(database_file_path, [:read, :binary])

  defp get_rootpage_for_table(sqlite_schema, table_name) do
    sqlite_schema.table.cells
    |> Enum.find_value(nil, fn
      %{cell_payload: %{record_payload: record_payload}}
      when elem(record_payload, 2) == table_name ->
        <<rootpage>> = elem(record_payload, 3)

        rootpage

      _ ->
        false
    end)
  end
end
