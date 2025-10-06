defmodule SQLiteSchemaReader do
  @moduledoc """
  Module for reading and interpreting the first page of a SQLite database file.

  The `sqlite_schema` table is a special table that contains the schema of the database,
  and is always located on the first page of the database file (page 1).

  The 100-byte database file header is found only on Page 1, meaning that root
  page has 100 fewer bytes of storage space available. It's always a table b-tree
  page: interior or leaf. Page 1 is the root page of a table b-tree, that holds a
  special table named 'sqlite_schema'. This b-tree is known as the 'schema table'
  since it stores the complete database schema.

  As page 1 contains the database file header, offsets are slightly different
  compared to other pages. This module provides functions to read and interpret
  the contents of the first page, taking into account the unique structure and
  layout of the schema table.

  You can read more about the `sqlite_schema` table in the official documentation:
  https://www.sqlite.org/schematab.html
  """

  @byte_offset_page_size 16
  @byte_offset_leaf_table_start 100

  defmodule DatabaseHeader do
    @enforce_keys [:page_size]
    defstruct [:page_size]
  end

  defmodule SQLiteSchema do
    @enforce_keys [:database_header, :table]
    defstruct [:database_header, :table]
  end

  @doc """
  Load the first page (page 1) of the SQLite database file into memory.
  """
  def load_page(file, opts \\ []) do
    :file.position(file, @byte_offset_page_size)
    <<page_size::16>> = IO.binread(file, 2)

    opts = Keyword.put(opts, :byte_offset_leaf_table_start, @byte_offset_leaf_table_start)

    sqlite_schema_table =
      LeafPageReader.load_page(file, page_size, opts)

    %SQLiteSchema{
      database_header: %DatabaseHeader{page_size: page_size},
      table: sqlite_schema_table
    }
  end
end
