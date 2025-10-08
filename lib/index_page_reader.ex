defmodule IndexPageReader do
  @moduledoc """
  Module for reading and interpreting both interior and leaf index pages.

  Accumulates row ids of matching keys in the index, based on the given `WHERE` clause
  (provided the column used in the `WHERE` clause is featured in an index).
  """

  import Helpers

  # Byte offsets from the start of the page
  @byte_offset_num_cells_in_page 3

  @byte_offset_leaf_index_cell_pointer_array 8

  @byte_offset_interior_index_right_most_pointer 8
  @byte_offset_interior_index_cell_pointer_array 12

  @page_type_indicator 0x02

  defmodule CellHeader do
    @moduledoc """
    Contains metadata about the cell in the leaf page.

    This is also where the rowid of the record is stored (not as an acutal column value).
    """

    @enforce_keys [:payload_size]
    defstruct [
      # Size of the payload, in bytes. The payload is the header + body of the record.
      # Bytes of this varint + the rowid are NOT included in the payload size.
      :payload_size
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

  defmodule RecordPayload do
    @moduledoc """
    Contains the index values for each serial type in the record header, plus the row id.
    """

    @enforce_keys [:values, :row_id]
    defstruct [
      # List of actual values for each column in the record.
      :values,

      # The integer key of the table record.
      :row_id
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

  def load_page(file, index, opts) do
    page_number = Keyword.get(opts, :page_number, 1)
    page_size = Keyword.fetch!(opts, :page_size)
    page_byte_offset = (page_number - 1) * page_size

    validate_page_type(file, page_byte_offset)

    do_load_page(file, index, page_number, opts)
  end

  defp do_load_page(file, index, page_number, opts) do
    page_size = Keyword.fetch!(opts, :page_size)
    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    case page_type do
      0x02 ->
        search_interior_page(file, index, page_number, opts)

      0x0A ->
        search_leaf_page(file, index, page_number, opts)
    end
  end

  defp search_interior_page(file, %Index{} = index, page_number, opts) do
    search_key = index.search_key
    page_size = Keyword.fetch!(opts, :page_size)
    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset + @byte_offset_num_cells_in_page)
    <<num_cells::16>> = IO.binread(file, 2)

    {first_cell, child_page_number} = read_interior_cell(file, 0, page_byte_offset)
    %RecordPayload{values: {value}, row_id: row_id} = first_cell.cell_payload.record_payload

    index =
      if search_key == value do
        Index.add_candidate_row_id(index, row_id)
      else
        index
      end

    cond do
      search_key <= value ->
        # Everything's under the left most child.
        do_load_page(
          file,
          index,
          child_page_number,
          opts
        )

      num_cells == 1 ->
        :file.position(file, page_byte_offset + @byte_offset_interior_index_right_most_pointer)
        <<right_most_child_page_number::32>> = IO.binread(file, 4)

        index =
          do_load_page(
            file,
            index,
            child_page_number,
            opts
          )

        do_load_page(
          file,
          index,
          right_most_child_page_number,
          opts
        )

      true ->
        do_search_interior_page(file, num_cells, index, page_byte_offset, opts)
    end
  end

  defp do_search_interior_page(
         file,
         num_cells,
         index,
         page_byte_offset,
         opts
       )
       when num_cells > 1 do
    search_key = index.search_key

    :file.position(file, page_byte_offset + @byte_offset_interior_index_right_most_pointer)
    <<right_most_child_page_number::32>> = IO.binread(file, 4)

    {index, last_child_page_number} =
      1..(num_cells - 1)
      |> Enum.reduce_while({index, -1}, fn cell_idx, {index, _} ->
        {cell, child_page_number} = read_interior_cell(file, cell_idx, page_byte_offset)
        %RecordPayload{values: {value}, row_id: row_id} = cell.cell_payload.record_payload

        index =
          if value == search_key do
            Index.add_candidate_row_id(index, row_id)
          else
            index
          end

        cond do
          search_key <= value ->
            # The same value can appear in multiple index pages, e.g.
            # when there are duplicate values in the indexed column. So we need to
            # search both the previous child page and the current child page.
            #
            # TODO: For indices with lots of duplicate values, multiple child index pages
            # can contain the duplicate keys (not just this one and the next child index
            # page). We need to visit ALL the child indices.
            index =
              do_load_page(
                file,
                index,
                child_page_number,
                opts
              )

            if child_page_number + 1 == right_most_child_page_number do
              index =
                do_load_page(
                  file,
                  index,
                  right_most_child_page_number,
                  opts
                )

              {:halt, {index, child_page_number}}
            else
              index =
                do_load_page(
                  file,
                  index,
                  child_page_number + 1,
                  opts
                )

              {:halt, {index, child_page_number}}
            end

          search_key > value ->
            {:cont, {index, child_page_number}}
        end
      end)

    if last_child_page_number + 1 == right_most_child_page_number do
      # We reached the end of the children and need to follow the right most pointer.
      do_load_page(
        file,
        index,
        right_most_child_page_number,
        opts
      )
    else
      index
    end
  end

  defp search_leaf_page(file, %Index{} = index, page_number, opts) do
    page_size = Keyword.fetch!(opts, :page_size)
    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset + @byte_offset_num_cells_in_page)
    <<num_cells::16>> = IO.binread(file, 2)

    search_key = index.search_key

    0..(num_cells - 1)
    |> Enum.reduce(index, fn cell_idx, index ->
      cell = read_leaf_cell(file, cell_idx, page_byte_offset)
      %RecordPayload{values: {value}, row_id: row_id} = cell.cell_payload.record_payload

      if search_key == value do
        Index.add_candidate_row_id(index, row_id)
      else
        index
      end
    end)
  end

  defp read_interior_cell(file, cell_idx, page_byte_offset) do
    byte_offset =
      cell_idx * 2 + @byte_offset_interior_index_cell_pointer_array + page_byte_offset

    :file.position(file, byte_offset)
    <<child_page_number_byte_offset::16>> = IO.binread(file, 2)

    # For now, just assuming 1 search key + row id in the index
    :file.position(file, page_byte_offset + child_page_number_byte_offset)
    <<child_page_number::32>> = IO.binread(file, 4)

    cell_header_byte_offset = child_page_number_byte_offset + 4

    {%CellHeader{} = cell_header, cell_header_size_bytes} =
      read_cell_header(file, cell_header_byte_offset, page_byte_offset)

    record_header_byte_offset = cell_header_byte_offset + cell_header_size_bytes

    %CellPayload{} =
      cell_payload = read_cell_payload(file, record_header_byte_offset, page_byte_offset)

    cell = %Cell{cell_header: cell_header, cell_payload: cell_payload}

    {cell, child_page_number}
  end

  defp read_leaf_cell(file, cell_idx, page_byte_offset) do
    byte_offset =
      cell_idx * 2 + @byte_offset_leaf_index_cell_pointer_array + page_byte_offset

    :file.position(file, byte_offset)
    <<cell_header_byte_offset::16>> = IO.binread(file, 2)

    {%CellHeader{} = cell_header, cell_header_size_bytes} =
      read_cell_header(file, cell_header_byte_offset, page_byte_offset)

    record_header_byte_offset = cell_header_byte_offset + cell_header_size_bytes

    %CellPayload{} =
      cell_payload = read_cell_payload(file, record_header_byte_offset, page_byte_offset)

    %Cell{cell_header: cell_header, cell_payload: cell_payload}
  end

  defp read_cell_header(file, cell_header_byte_offset, page_byte_offset) do
    :file.position(file, page_byte_offset + cell_header_byte_offset)
    {cell_header_size_bytes, cell_payload_size_bytes} = get_varint(file)

    cell_header = %CellHeader{payload_size: cell_payload_size_bytes}

    {cell_header, cell_header_size_bytes}
  end

  defp read_cell_payload(file, record_header_byte_offset, page_byte_offset) do
    %RecordHeader{header_size: record_header_size_bytes, serial_types: serial_types} =
      record_header = read_record_header(file, record_header_byte_offset, page_byte_offset)

    record_payload_byte_offset = record_header_byte_offset + record_header_size_bytes

    record_payload =
      read_record_payload(file, serial_types, record_payload_byte_offset, page_byte_offset)

    %CellPayload{record_header: record_header, record_payload: record_payload}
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

    %RecordHeader{header_size: record_header_size_bytes, serial_types: column_types}
  end

  defp read_record_payload(file, serial_types, record_payload_byte_offset, page_byte_offset) do
    :file.position(file, page_byte_offset + record_payload_byte_offset)

    values =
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

    row_id =
      values
      |> List.last()
      |> :binary.decode_unsigned()

    values =
      values
      |> List.to_tuple()
      |> then(fn tuple ->
        Tuple.delete_at(tuple, tuple_size(tuple) - 1)
      end)

    %RecordPayload{values: values, row_id: row_id}
  end

  defp validate_page_type(file, page_byte_offset) do
    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    if page_type != @page_type_indicator,
      do: raise("Not an interior page, found `0x#{Integer.to_string(page_type, 16)}`")
  end
end
