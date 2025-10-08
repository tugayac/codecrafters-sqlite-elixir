defmodule InteriorTablePageReader do
  @moduledoc """
  Module for reading and interpreting interior pages of a SQLite database file.

  Interior pages are a type of B-tree page that store pointers to other pages that
  contain child pages.

  An interior page contains K keys together with K+1 pointers to child b-tree pages.
  A'pointer' in an interior b-tree page is just the 32-bit unsigned integer page
  number of the child page.

  An interior page always starts with a 1-byte page type indicator, indicated by the
  value `0x05`.
  """

  import Helpers

  # Byte offsets from the start of the page
  @byte_offset_num_cells_in_page 3
  @byte_offset_right_most_pointer 8
  # Note, this is different compared to a leaf page
  @byte_offset_cell_pointer_array 12

  @page_type_indicator 0x05

  def load_page(file, table, opts) do
    page_number = Keyword.get(opts, :page_number, 1)
    page_size = Keyword.fetch!(opts, :page_size)

    page_byte_offset = (page_number - 1) * page_size

    validate_page_type(file, page_byte_offset)

    index = Keyword.get(opts, :index, nil)

    if index do
      do_load_page_with_index(file, page_number, table, index, opts)
    else
      do_load_page(file, page_number, table, opts)
    end
  end

  defp do_load_page_with_index(file, page_number, table, index, opts) do
    page_size = Keyword.fetch!(opts, :page_size)
    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    case page_type do
      0x0D ->
        opts = Keyword.put(opts, :page_number, page_number)
        LeafTablePageReader.load_page(file, table, opts)

      0x05 ->
        search_interior_table_page(file, page_number, table, index, opts)
    end
  end

  defp do_load_page(file, page_number, table, opts) do
    page_size = Keyword.fetch!(opts, :page_size)

    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    case page_type do
      0x0D ->
        opts = Keyword.put(opts, :page_number, page_number)
        LeafTablePageReader.load_page(file, table, opts)

      0x05 ->
        :file.position(file, page_byte_offset + @byte_offset_num_cells_in_page)
        <<num_cells::16>> = IO.binread(file, 2)

        table =
          0..(num_cells - 1)
          |> Enum.reduce(table, fn cell_idx, table ->
            byte_offset = cell_idx * 2 + @byte_offset_cell_pointer_array + page_byte_offset

            :file.position(file, byte_offset)
            <<child_page_byte_offset::16>> = IO.binread(file, 2)

            :file.position(file, page_byte_offset + child_page_byte_offset)
            <<child_page_number::32>> = IO.binread(file, 4)

            do_load_page(file, child_page_number, table, opts)
          end)

        :file.position(file, page_byte_offset + @byte_offset_right_most_pointer)
        <<right_most_pointer::32>> = IO.binread(file, 4)

        do_load_page(file, right_most_pointer, table, opts)
    end
  end

  defp search_interior_table_page(file, page_number, table, index, opts) do
    page_size = Keyword.fetch!(opts, :page_size)
    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset + @byte_offset_num_cells_in_page)
    <<num_cells::16>> = IO.binread(file, 2)

    {index, child_pages_to_visit} =
      0..(num_cells - 1)
      |> Enum.reduce({index, []}, fn cell_idx, {index, acc} ->
        {child_page_number, max_row_id} =
          read_interior_table_cell(file, cell_idx, page_byte_offset)

        {index, row_ids} = Index.find_all_and_remove_candidate_row_ids(index, &(&1 <= max_row_id))

        if length(row_ids) > 0 do
          {index, [{child_page_number, row_ids} | acc]}
        else
          {index, acc}
        end
      end)

    # Get last left child page. The key for this indicates the min row id in the right most child,
    # which we can check to see if it needs to be visited.
    {_, max_row_id} =
      read_interior_table_cell(file, num_cells - 1, page_byte_offset)

    {index, row_ids} = Index.find_all_and_remove_candidate_row_ids(index, &(&1 > max_row_id))

    child_pages_to_visit =
      if length(row_ids) > 0 do
        :file.position(file, page_byte_offset + @byte_offset_right_most_pointer)
        <<right_most_child_page::32>> = IO.binread(file, 4)

        [{right_most_child_page, row_ids} | child_pages_to_visit]
      else
        child_pages_to_visit
      end

    # Visit only the necessary child pages
    child_pages_to_visit
    |> Enum.reverse()
    |> Enum.reduce(table, fn {child_page_number, row_ids}, table ->
      index = %Index{index | candidate_row_ids: row_ids}
      opts = Keyword.put(opts, :index, index)
      do_load_page_with_index(file, child_page_number, table, index, opts)
    end)
  end

  defp read_interior_table_cell(file, cell_idx, page_byte_offset) do
    byte_offset = cell_idx * 2 + @byte_offset_cell_pointer_array + page_byte_offset

    # Read cell pointer
    :file.position(file, byte_offset)
    <<cell_header_byte_offset::16>> = IO.binread(file, 2)

    # Read cell content: child page pointer + key (row ID boundary)
    :file.position(file, page_byte_offset + cell_header_byte_offset)
    <<child_page_number::32>> = IO.binread(file, 4)

    # Read the key (row ID boundary) as a varint
    {_varint_size_bytes, key} = get_varint(file)

    {child_page_number, key}
  end

  defp validate_page_type(file, page_byte_offset) do
    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    if page_type != @page_type_indicator,
      do: raise("Not an interior page, found `0x#{Integer.to_string(page_type, 16)}`")
  end
end
