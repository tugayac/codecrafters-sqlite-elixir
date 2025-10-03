defmodule CLI do
  @moduledoc false

  import Bitwise, only: [<<<: 2, >>>: 2]

  alias Parser.CreateTable
  alias Parser.Select

  @page_size_offset 16
  @first_page_header_offset 100
  @num_cells_offset 3
  @cell_pointer_array_offset 8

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
    file = File.open!(database_file_path, [:read, :binary])

    page_size = db_page_size(file)
    IO.puts("database page size: #{page_size}")

    num_tables = sqlite_schema_num_cells(file)
    IO.puts("number of tables: #{num_tables}")
  end

  # Print a list of all the tables in the DB file.
  defp command(".tables", opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)
    file = File.open!(database_file_path, [:read, :binary])
    rows = read_table_cells(file)

    Enum.each(rows, fn ["table", _, table_name | _] -> IO.write("#{table_name} ") end)
  end

  # Execute a given SQL command.
  defp command(sql, opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)
    file = File.open!(database_file_path, [:read, :binary])

    case Parser.parse(sql) do
      {:ok, %Select{columns: [:count_all], from: table_name}} ->
        file
        |> get_number_of_rows_for_table(table_name)
        |> IO.puts()

      {:ok, %Select{columns: select_columns, from: table_name, where: where_clause}} ->
        [_, _, _, <<rootpage>>, create_table_sql] =
          file
          |> read_table_cells()
          |> Enum.find_value(fn
            ["table", _, ^table_name | _] = row -> row
            _ -> false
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

        file
        |> read_table_cells(%{page: rootpage, where: where_opts})
        |> Stream.map(fn row ->
          col_indices
          |> Stream.map(fn col_index -> Enum.at(row, col_index) end)
          |> Enum.intersperse("|")
        end)
        |> Enum.each(&IO.puts/1)
    end
  end

  defp db_page_size(file) do
    # Skip the first 16 bytes of the header
    :file.position(file, @page_size_offset)
    <<page_size::16>> = IO.binread(file, 2)

    page_size
  end

  defp get_number_of_rows_for_table(file, table_name) do
    rows = read_table_cells(file)

    rootpage =
      Enum.find_value(rows, nil, fn
        ["table", _, ^table_name, <<rootpage>> | _] -> rootpage
        _ -> false
      end)

    page_size = db_page_size(file)

    sqlite_schema_num_cells(file, (rootpage - 1) * page_size)
  end

  # Retrieves the cells that contain table definitions.
  defp read_table_cells(file, opts \\ %{}) do
    row_opts = Map.take(opts, [:where])
    page = Map.get(opts, :page, 1)

    page_size =
      if page > 1 do
        db_page_size(file)
      end

    page_offset =
      if page == 1 do
        @first_page_header_offset
      else
        (page - 1) * page_size
      end

    num_cells = sqlite_schema_num_cells(file, page_offset)

    0..(num_cells - 1)
    |> Stream.map(fn cell_idx ->
      byte_offset = cell_idx * 2 + @cell_pointer_array_offset + page_offset

      cell_content_area_offset = get_cell_content_offset(file, byte_offset)

      cell_content_area_offset =
        if page == 1 do
          # The first page starts at byte offset 100, however all the byte offsets
          # in the file in page 1 are absolute, so we can't use the same relative
          # offset calculation for page 1...
          cell_content_area_offset
        else
          cell_content_area_offset + page_offset
        end

      # Move pointer to the start of the cell content area
      # so we can start reading cell contents
      :file.position(file, cell_content_area_offset)

      # The first varint tells us the size of the payload, in
      # bytes. The payload is the header + body of the record.
      # Bytes of this varint + the rowid are NOT included in
      # the payload size.
      {varint_bytes, _payload_size_bytes} = get_varint(file)

      {:ok, start_of_rowid_varint} =
        :file.position(file, cell_content_area_offset + varint_bytes)

      # The second varint tells us the rowid of the record.
      {rowid_varint_bytes, _rowid} = get_varint(file)

      {:ok, start_of_record_header} =
        :file.position(file, start_of_rowid_varint + rowid_varint_bytes)

      start_of_record_header
    end)
    |> Stream.map(fn start_of_record_header ->
      read_table_row(file, start_of_record_header, row_opts)
    end)
    |> Enum.reject(&is_nil/1)
  end

  # Let K be the number of cells on the btree. The cell pointer array
  # consists of K 2-byte integer offsets to the cell contents. The cell
  # pointers are arranged in key order with left-most cell (the cell
  # with the smallest key) first and the right-most cell (the cell with
  # the largest key) last.
  defp get_cell_content_offset(file, byte_offset) do
    :file.position(file, byte_offset)
    <<cell_content_offset::16>> = IO.binread(file, 2)

    cell_content_offset
  end

  # Returns the number of cells recorded in the SQLite database file
  # Since we are only dealing with tables and no indexes, the number
  # of cells is the same as the number of tables.
  #
  # The first page of the database file starts at byte offset 100. Data
  # before byte offset 100 is metadata about the SQLite DB file itself.
  defp sqlite_schema_num_cells(file, page_offset \\ @first_page_header_offset) do
    :file.position(file, page_offset + @num_cells_offset)
    <<num_cells::16>> = IO.binread(file, 2)

    num_cells
  end

  defp read_table_row(file, start_of_record_header, opts) do
    {:ok, serial_types, record_header_size_bytes} =
      cell_payload_record_header(file, start_of_record_header)

    record_payload_start_position = start_of_record_header + record_header_size_bytes

    where_clause = Map.get(opts, :where)
    row = get_row(file, serial_types, record_payload_start_position)

    case where_clause do
      %{clause: {:equal, _column, {:string, string_literal}}, col_index: col_index} ->
        if Enum.at(row, col_index) == string_literal do
          row
        else
          nil
        end

      nil ->
        row
    end
  end

  defp cell_payload_record_header(file, start_of_record_header) do
    :file.position(file, start_of_record_header)

    # The record header size includes the size of the varint_size_bytes
    # as well.
    {varint_size_bytes, record_header_size_bytes} = get_varint(file)
    remaining_header_bytes = record_header_size_bytes - varint_size_bytes

    :file.position(file, start_of_record_header + varint_size_bytes)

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

    {:ok, column_types, record_header_size_bytes}
  end

  defp get_row(file, serial_types, row_start_position) do
    :file.position(file, row_start_position)

    Enum.map(serial_types, fn serial_type ->
      byte_size = get_column_record_size(serial_type)

      # Assume ASCII text for now
      binary = IO.binread(file, byte_size)

      case serial_type do
        n when n >= 13 and rem(n, 2) == 1 ->
          to_string(binary)

        _ ->
          binary
      end
    end)
  end

  # Returns the byte size of the record at the given column.
  defp get_column_record_size(serial_type) do
    case serial_type do
      type when type in [0, 8, 9, 12, 13] -> 0
      type when type >= 1 and type <= 4 -> type
      5 -> 6
      6 -> 8
      7 -> 8
      n when n >= 12 and rem(n, 2) == 0 -> (n - 12) >>> 1
      n when n >= 13 and rem(n, 2) == 1 -> (n - 13) >>> 1
      _ -> 0
    end
  end

  # Varints can be anywhere between 1 to 9 bytes long.
  # The first 8 bytes of a varint have the MSB used as
  # a continuation bit. If the MSB is 1, then the varint
  # continues in the next byte. If the MSB is 0, then
  # this is the last byte of the varint. The 9th byte
  # of a varint uses all 8 bits to encode the value.
  defp get_varint(file) do
    Stream.repeatedly(fn -> IO.binread(file, 1) end)
    |> Enum.reduce_while({0, 0}, fn
      <<part>>, {8, acc} ->
        {:halt, {9, (acc <<< 8) + part}}

      <<0::1, part::7>>, {bytes, acc} ->
        {:halt, {bytes + 1, (acc <<< 7) + part}}

      <<1::1, part::7>>, {bytes, acc} ->
        {:cont, {bytes + 1, (acc <<< 7) + part}}
    end)
  end

  # Based on https://www.sqlite.org/fileformat2.html#record_format
  defp debug_table_column_types(columns) do
    if debug_mode?() do
      Enum.each(columns, fn column_bytes ->
        IO.write("Column bytes: #{column_bytes}; ")

        case column_bytes do
          0 -> IO.puts("NULL")
          1 -> IO.puts("8-bit signed integer")
          2 -> IO.puts("16-bit signed integer")
          3 -> IO.puts("24-bit signed integer")
          4 -> IO.puts("32-bit signed integer")
          5 -> IO.puts("48-bit signed integer")
          6 -> IO.puts("64-bit signed integer")
          7 -> IO.puts("IEEE floating point number")
          8 -> IO.puts("Integer constant 0")
          9 -> IO.puts("Integer constant 1")
          n when n >= 12 and rem(n, 2) == 0 -> IO.puts("BLOB of size #{(n - 12) >>> 1}")
          n when n >= 13 and rem(n, 2) == 1 -> IO.puts("String of size #{(n - 13) >>> 1}")
          _ -> IO.puts("Unknown column type: #{column_bytes}")
        end
      end)
    end

    columns
  end

  defp debug_mode? do
    debug = System.get_env("DEBUG_EX_SQLITE", "0") |> String.to_integer()

    debug == 1
  end
end
