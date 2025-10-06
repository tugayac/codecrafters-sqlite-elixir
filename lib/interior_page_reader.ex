defmodule InteriorPageReader do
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

  # Byte offsets from the start of the page
  @byte_offset_num_cells_in_page 3
  @byte_offset_right_most_pointer 8
  # Note, this is different compared to a leaf page
  @byte_offset_cell_pointer_array 12

  @page_type_indicator 0x05

  defmodule InteriorPage do
    @enforce_keys [:children]
    defstruct [:children]
  end

  def load_page(file, page_size, opts) do
    page_number = Keyword.get(opts, :page_number, 1)

    page_byte_offset = (page_number - 1) * page_size

    validate_page_type(file, page_byte_offset)

    children = do_load_page(file, page_number, page_size, opts)

    %InteriorPage{children: children}
  end

  defp do_load_page(file, page_number, page_size, opts) do
    page_byte_offset = (page_number - 1) * page_size

    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    case page_type do
      0x0D ->
        leaf_page_opts = Keyword.put(opts, :page_number, page_number)
        LeafPageReader.load_page(file, page_size, leaf_page_opts)

      0x05 ->
        :file.position(file, page_byte_offset + @byte_offset_num_cells_in_page)
        <<num_cells::16>> = IO.binread(file, 2)

        children =
          0..(num_cells - 1)
          |> Enum.map(fn cell_idx ->
            byte_offset = cell_idx * 2 + @byte_offset_cell_pointer_array + page_byte_offset

            :file.position(file, byte_offset)
            <<left_child_page_byte_offset::16>> = IO.binread(file, 2)

            :file.position(file, page_byte_offset + left_child_page_byte_offset)
            <<left_child_page_number::32>> = IO.binread(file, 4)

            do_load_page(file, left_child_page_number, page_size, opts)
          end)
          |> List.flatten()

        :file.position(file, page_byte_offset + @byte_offset_right_most_pointer)
        <<right_most_pointer::32>> = IO.binread(file, 4)

        [do_load_page(file, right_most_pointer, page_size, opts) | children]
    end
  end

  defp validate_page_type(file, page_byte_offset) do
    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    if page_type != @page_type_indicator,
      do: raise("Not an interior page, found `0x#{Integer.to_string(page_type, 16)}`")
  end
end
