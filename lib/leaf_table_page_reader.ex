defmodule LeafTablePageReader do
  @moduledoc """
  Module for reading and interpreting leaf pages of a SQLite database file.

  Leaf pages are a type of B-tree page that store the actual data records (rows) of a table.

  A leaf page always starts with a 1-byte page type indicator, indicated by the value `0x0D`.
  """

  import Helpers

  alias Parser.Select
  alias Table.Column

  @page_type_indicator 0x0D

  # Byte offsets from the start of the page type header's byte
  @byte_offset_num_cells_in_page 3
  @byte_offset_cell_pointer_array 8

  defmodule CellHeader do
    @moduledoc """
    Contains metadata about the cell in the leaf page.

    This is also where the rowid of the record is stored (not as an acutal column value).
    """

    @enforce_keys [:payload_size, :row_id]
    defstruct [
      # Size of the payload, in bytes. The payload is the header + body of the record.
      # Bytes of this varint + the rowid are NOT included in the payload size.
      :payload_size,

      # The integer key of the table record.
      :row_id
    ]
  end

  defmodule RecordHeader do
    @moduledoc """
    Contains metadata about the record stored in the cell.
    """

    defstruct [
      # Size of the record header, in bytes. Includes this varint in the size.
      :header_size,

      # List of serial types for each column in the record.
      :serial_types
    ]
  end

  defmodule CellPayload do
    @moduledoc """
    Contains the actual values and the metadata of each column in the cell.
    """

    @enforce_keys [:record_header, :record_payload]
    defstruct [
      :record_header,

      # List of actual values for each column in the record.
      :record_payload
    ]
  end

  defmodule Cell do
    @moduledoc """
    Contains the contents of a cell in a leaf page.
    """

    @enforce_keys [:cell_header, :cell_payload]
    defstruct [:cell_header, :cell_payload]
  end

  @doc """
  Loads a leaf page from the given file into the given `Table` struct.

  ## Available options

    * `:page_number` - The page number to load (1-indexed). Defaults to `1`.
    * `:byte_offset_leaf_table_start` -
        Additional byte offset to indicate the starting byte of
        the leaf page data. Useful for page 1 where the table data
        starts from byte 100 due to the database header. Defaults to `0`.
    * `:where` - A map with the following keys:
      * `:clause` - A tuple representing the where clause. Currently only supports
                    `{:equal, column_index, {:string, string_literal}}`.
      * `:col_index` - The index of the column to apply the where clause on (0-indexed).

  ## Regarding Page 1

  Page 1 of a SQLite database file contains a 100-byte database header. This means
  that the actual leaf page data starts from byte 100. To correctly read page 1,
  you need to provide the option `byte_offset_leaf_table_start: 100`, if you are
  loading page 1.

  The `:byte_offset_leaf_table_start` option is only used for the first few bytes
  of the leaf page. This includes the page type byte, number of cells, and the cell pointer
  array. The actual cell data is not affected by this offset, as the cell pointers
  are absolute offsets from the start of the page.
  """
  @spec load_page(
          file :: File.io_device(),
          table :: Table.t(),
          opts :: keyword()
        ) :: Table.t()
  def load_page(file, %Table{} = table, opts) do
    page_number = Keyword.get(opts, :page_number, 1)
    page_byte_offset = (page_number - 1) * table.metadata.page_size

    validate_page_type(file, page_byte_offset, opts)

    index = Keyword.get(opts, :index, nil)

    if index do
      do_load_page(file, table, index, opts)
    else
      do_load_page(file, table, nil, opts)
    end
  end

  defp do_load_page(file, %Table{} = table, %Index{} = index, opts) do
    page_number = Keyword.get(opts, :page_number, 1)
    page_byte_offset = (page_number - 1) * table.metadata.page_size

    select_opts = Keyword.get(opts, :select, nil)

    case select_opts do
      %Select{columns: [:count_all]} ->
        Table.add_count_all(table, length(index.candidate_row_ids))

      %Select{columns: selected_column_names} ->
        table_columns = table.metadata.table_columns
        column_names_to_indices = column_names_to_indices(table_columns)
        opts = Keyword.put(opts, :column_names_to_indices, column_names_to_indices)

        rows =
          file
          |> read_cells_by_row_ids(index.candidate_row_ids, page_byte_offset, opts)
          |> select_columns(selected_column_names, opts)

        table
        |> Table.append_rows(rows)
        |> Table.set_selected_columns(selected_column_names)

      nil ->
        table_columns = table.metadata.table_columns
        column_names_to_indices = column_names_to_indices(table_columns)
        opts = Keyword.put(opts, :column_names_to_indices, column_names_to_indices)

        cells = read_cells_by_row_ids(file, index.candidate_row_ids, page_byte_offset, opts)

        Table.append_rows(table, Enum.map(cells, & &1.cell_payload.record_payload))
    end
  end

  defp do_load_page(file, %Table{} = table, _index, opts) do
    page_number = Keyword.get(opts, :page_number, 1)
    page_byte_offset = (page_number - 1) * table.metadata.page_size

    num_cells = read_num_cells(file, page_byte_offset, opts)

    select_opts = Keyword.get(opts, :select, nil)

    case select_opts do
      %Select{columns: [:count_all]} ->
        Table.add_count_all(table, num_cells)

      %Select{columns: selected_column_names} ->
        table_columns = table.metadata.table_columns
        column_names_to_indices = column_names_to_indices(table_columns)
        opts = Keyword.put(opts, :column_names_to_indices, column_names_to_indices)

        rows =
          file
          |> read_cells(num_cells, page_byte_offset, opts)
          |> select_columns(selected_column_names, opts)

        table
        |> Table.append_rows(rows)
        |> Table.set_selected_columns(selected_column_names)

      nil ->
        table_columns = table.metadata.table_columns
        column_names_to_indices = column_names_to_indices(table_columns)
        opts = Keyword.put(opts, :column_names_to_indices, column_names_to_indices)

        cells = read_cells(file, num_cells, page_byte_offset, opts)

        Table.append_rows(table, Enum.map(cells, & &1.cell_payload.record_payload))
    end
  end

  defp read_num_cells(file, page_byte_offset, opts) do
    byte_offset_leaf_table_start = byte_offset_leaf_table_start(opts)

    :file.position(
      file,
      page_byte_offset + @byte_offset_num_cells_in_page + byte_offset_leaf_table_start
    )

    <<num_cells::16>> = IO.binread(file, 2)

    num_cells
  end

  defp read_cells_by_row_ids(file, row_ids, page_byte_offset, opts) do
    byte_offset_leaf_table_start = byte_offset_leaf_table_start(opts)
    num_cells = read_num_cells(file, page_byte_offset, opts)

    # Read all cell pointers first
    cell_pointers =
      0..(num_cells - 1)
      |> Enum.map(fn cell_idx ->
        byte_offset =
          cell_idx * 2 + page_byte_offset + @byte_offset_cell_pointer_array +
            byte_offset_leaf_table_start

        :file.position(file, byte_offset)
        <<cell_header_byte_offset::16>> = IO.binread(file, 2)

        # Read the cell header to get the row_id
        :file.position(file, page_byte_offset + cell_header_byte_offset)
        {varint_size_bytes, _cell_payload_size_bytes} = get_varint(file)

        {:ok, _start_of_rowid_varint} =
          :file.position(file, page_byte_offset + cell_header_byte_offset + varint_size_bytes)

        {_rowid_varint_bytes, row_id} = get_varint(file)

        {row_id, cell_header_byte_offset}
      end)
      |> List.to_tuple()

    {first_row_id, _} = elem(cell_pointers, 0)
    {last_row_id, _} = elem(cell_pointers, tuple_size(cell_pointers) - 1)

    row_ids
    |> Enum.reduce([], fn row_id, cells ->
      # TODO: This shouldn't be necessary, as the `InteriorTablePageReader` module
      # only reads leaf pages that are confirmed to contain the row id, based on the
      # index.
      if row_id < first_row_id or row_id > last_row_id do
        cells
      else
        # TODO: The binary search here may not be necessary. If the row_ids are sorted,
        # then we can iterate through the leaf page cells in order, as we're guaranteed
        # to find all the row ids.
        #
        # The binary search here requires us to read all the cells, and convert the list
        # into a Tuple, which already costs at least O(n).
        #
        # An alternative could be to traverse the leaf page using binary search, without
        # reading all the cells in (we have the starting offset for all cells in the cell
        # pointer array).
        {^row_id, cell_header_byte_offset} = binary_search_tuple(cell_pointers, row_id)

        updated_opts =
          case Keyword.get(opts, :select) do
            %Select{} = select -> Keyword.put(opts, :select, %Select{select | where: nil})
            _ -> opts
          end

        cell = read_cell(file, cell_header_byte_offset, page_byte_offset, updated_opts)

        [cell | cells]
      end
    end)
  end

  defp read_cells(_, 0, _, _), do: []

  defp read_cells(file, num_cells, page_byte_offset, opts) do
    byte_offset_leaf_table_start = byte_offset_leaf_table_start(opts)

    0..(num_cells - 1)
    |> Stream.map(fn cell_idx ->
      byte_offset =
        cell_idx * 2 + page_byte_offset + @byte_offset_cell_pointer_array +
          byte_offset_leaf_table_start

      :file.position(file, byte_offset)
      <<cell_header_byte_offset::16>> = IO.binread(file, 2)

      read_cell(file, cell_header_byte_offset, page_byte_offset, opts)
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp read_cell(file, cell_header_byte_offset, page_byte_offset, opts) do
    {%CellHeader{} = cell_header, cell_header_size_bytes} =
      read_cell_header(file, cell_header_byte_offset, page_byte_offset)

    record_header_byte_offset = cell_header_byte_offset + cell_header_size_bytes

    case read_cell_payload(
           file,
           cell_header.row_id,
           record_header_byte_offset,
           page_byte_offset,
           opts
         ) do
      %CellPayload{} = cell_payload -> %Cell{cell_header: cell_header, cell_payload: cell_payload}
      _ -> nil
    end
  end

  defp read_cell_header(file, cell_header_byte_offset, page_byte_offset) do
    :file.position(file, page_byte_offset + cell_header_byte_offset)
    {varint_size_bytes, cell_payload_size_bytes} = get_varint(file)

    {:ok, start_of_rowid_varint} =
      :file.position(file, page_byte_offset + cell_header_byte_offset + varint_size_bytes)

    {rowid_varint_bytes, row_id} = get_varint(file)

    {:ok, _record_header_byte_offset} =
      :file.position(file, start_of_rowid_varint + rowid_varint_bytes)

    cell_header = %CellHeader{payload_size: cell_payload_size_bytes, row_id: row_id}
    cell_header_size_bytes = varint_size_bytes + rowid_varint_bytes

    {cell_header, cell_header_size_bytes}
  end

  defp read_cell_payload(file, row_id, record_header_byte_offset, page_byte_offset, opts) do
    %RecordHeader{header_size: record_header_size_bytes, serial_types: serial_types} =
      record_header = read_record_header(file, record_header_byte_offset, page_byte_offset)

    record_payload_byte_offset = record_header_byte_offset + record_header_size_bytes

    %Select{where: where_clause} = Keyword.get(opts, :select, %Select{})

    row = read_record_payload(file, serial_types, record_payload_byte_offset, page_byte_offset)

    column_names_to_indices = Keyword.fetch!(opts, :column_names_to_indices)

    # When an SQL table includes an INTEGER PRIMARY KEY column (which aliases the rowid)
    # then that column appears in the record as a NULL value. In this case, we replace that
    # NULL value with the actual rowid, which is the b-tree key for this cell.
    row =
      case Map.fetch(column_names_to_indices, "id") do
        {:ok, id_col_index} ->
          put_elem(row, id_col_index, row_id)

        :error ->
          # This means the table does not have an `INTEGER PRIMARY KEY` as its ID column.
          row
      end

    case where_clause do
      {:equal, {:column_name, column_name}, {:string, string_literal}} ->
        col_index = Map.fetch!(column_names_to_indices, column_name)

        if elem(row, col_index) == string_literal do
          %CellPayload{record_header: record_header, record_payload: row}
        else
          nil
        end

      nil ->
        %CellPayload{record_header: record_header, record_payload: row}
    end
  end

  defp read_record_header(file, record_header_byte_offset, page_byte_offset) do
    :file.position(file, page_byte_offset + record_header_byte_offset)
    {varint_size_bytes, record_header_size_bytes} = get_varint(file)
    remaining_header_bytes = record_header_size_bytes - varint_size_bytes

    :file.position(file, page_byte_offset + record_header_byte_offset + varint_size_bytes)

    column_types =
      Stream.repeatedly(fn -> file end)
      |> Enum.reduce_while({remaining_header_bytes, []}, fn
        file, {remaining_bytes, acc} when remaining_bytes > 0 ->
          {size_bytes, varint} = get_varint(file)

          {:cont, {remaining_bytes - size_bytes, [varint | acc]}}

        _file, {0, acc} ->
          {:halt, Enum.reverse(acc)}
      end)
      |> debug_table_column_types()

    %RecordHeader{header_size: record_header_size_bytes, serial_types: column_types}
  end

  defp read_record_payload(file, serial_types, record_payload_byte_offset, page_byte_offset) do
    :file.position(file, page_byte_offset + record_payload_byte_offset)

    serial_types
    |> Enum.map(fn serial_type ->
      byte_size = get_column_record_size(serial_type)

      # Assume ASCII text for now
      binary = IO.binread(file, byte_size)

      case serial_type do
        0 ->
          nil

        n when n >= 13 and rem(n, 2) == 1 ->
          to_string(binary)

        _ ->
          binary
      end
    end)
    |> List.to_tuple()
  end

  defp column_names_to_indices(table_columns) do
    table_columns
    |> Stream.with_index()
    |> Stream.map(fn {%Column{name: name}, index} -> {name, index} end)
    |> Enum.into(%{})
  end

  defp select_columns(cells, selected_column_names, opts) do
    column_names_to_indices = Keyword.fetch!(opts, :column_names_to_indices)

    selected_column_indices =
      selected_column_names
      |> Enum.map(fn selected_column ->
        Map.fetch!(column_names_to_indices, selected_column)
      end)

    Enum.map(cells, fn cell ->
      row = cell.cell_payload.record_payload

      selected_column_indices
      |> Enum.map(fn col_index -> elem(row, col_index) end)
      |> case do
        [single_value] -> single_value
        multiple_values -> List.to_tuple(multiple_values)
      end
    end)
  end

  defp validate_page_type(file, page_byte_offset, opts) do
    byte_offset_leaf_table_start = byte_offset_leaf_table_start(opts)

    :file.position(file, page_byte_offset + byte_offset_leaf_table_start)
    <<page_type::8>> = IO.binread(file, 1)

    if page_type != @page_type_indicator,
      do: raise("Not a leaf page, found `0x#{Integer.to_string(page_type, 16)}`")
  end

  defp byte_offset_leaf_table_start(opts) do
    Keyword.get(opts, :byte_offset_leaf_table_start, 0)
  end

  defp binary_search_tuple(tuple, target, left \\ 0, right \\ nil) when is_tuple(tuple) do
    right = right || tuple_size(tuple) - 1

    if left > right do
      nil
    else
      mid = div(left + right, 2)
      {mid_row_id, _} = elem(tuple, mid)

      cond do
        mid_row_id == target -> elem(tuple, mid)
        mid_row_id < target -> binary_search_tuple(tuple, target, mid + 1, right)
        mid_row_id > target -> binary_search_tuple(tuple, target, left, mid - 1)
      end
    end
  end
end
