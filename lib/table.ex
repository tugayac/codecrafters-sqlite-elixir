defmodule Table do
  @moduledoc """
  A virtual representation of a table in the SQLite database.

  While a table may be stored across multiple pages in the database file,
  this struct represents the entire table as a single entity. It contains
  only contains the rows/columns of the table after any SQL statments have
  been applied (e.g. filtering with a WHERE clause).
  """

  defmodule Column do
    @type t :: %__MODULE__{
            name: String.t(),
            type: String.t()
          }

    @enforce_keys [:name, :type]
    defstruct [:name, :type]
  end

  defmodule Metadata do
    @type t :: %__MODULE__{
            page_size: non_neg_integer(),
            columns: [String.t()],
            num_rows: non_neg_integer()
          }

    @enforce_keys [:page_size, :columns, :num_rows]
    defstruct [:page_size, :columns, :num_rows]
  end

  defstruct [:metadata, :rows]

  @type t :: %__MODULE__{
          metadata: Metadata.t(),
          rows: [any() | tuple()]
        }

  def new do
    %__MODULE__{
      metadata: %Metadata{num_rows: 0, columns: [], page_size: 0},
      rows: []
    }
  end

  def set_page_size(%__MODULE__{} = table, page_size) do
    %__MODULE__{
      table
      | metadata: %Metadata{table.metadata | page_size: page_size}
    }
  end

  def set_columns(%__MODULE__{} = table, columns) do
    columns =
      Enum.map(columns, fn
        {name, type} -> %Column{name: name, type: type}
        %Column{} = column -> column
      end)

    %__MODULE__{
      table
      | metadata: %Metadata{table.metadata | columns: columns}
    }
  end

  @doc """
  Increments the total number of rows in the table by the given count.

  Useful when loading multiple pages of a table, for a `SELECT COUNT(*) ...` query.
  """
  def add_count_all(%__MODULE__{} = table, count) do
    %__MODULE__{
      table
      | metadata: %Metadata{table.metadata | num_rows: table.metadata.num_rows + count}
    }
  end

  @doc """
  Appends the given list of rows to the table, keeping them in the order they were read.
  """
  def append_rows(%__MODULE__{} = table, new_rows) when is_list(new_rows) do
    rows = List.flatten([new_rows | table.rows])
    row_count = length(new_rows) + table.metadata.num_rows

    %__MODULE__{table | rows: rows, metadata: %Metadata{table.metadata | num_rows: row_count}}
  end
end
