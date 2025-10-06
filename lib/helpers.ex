defmodule Helpers do
  @moduledoc """
  SQLite file reader helper functions.
  """

  import Bitwise, only: [<<<: 2, >>>: 2]

  @doc """
  Varints can be anywhere between 1 to 9 bytes long.
  The first 8 bytes of a varint have the MSB used as
  a continuation bit. If the MSB is 1, then the varint
  continues in the next byte. If the MSB is 0, then
  this is the last byte of the varint. The 9th byte
  of a varint uses all 8 bits to encode the value.

  Does NOT position the file before reading, however, moves the file cursor
  as it advances through the bytes of the varint.
  """
  def get_varint(file) do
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

  @doc """
  Returns the byte size of the record at the given column.
  """
  def get_column_record_size(serial_type) do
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

  @doc """
  Get the page type of the page at the given offset.

  May return the following:
  - A value of 2 (0x02) means the page is an interior index b-tree page.
  - A value of 5 (0x05) means the page is an interior table b-tree page.
  - A value of 10 (0x0a) means the page is a leaf index b-tree page.
  - A value of 13 (0x0d) means the page is a leaf table b-tree page.
  """
  def get_page_type(file, page_number, page_size) do
    page_byte_offset = (page_number - 1) * page_size
    :file.position(file, page_byte_offset)
    <<page_type::8>> = IO.binread(file, 1)

    page_type
  end

  # Based on https://www.sqlite.org/fileformat2.html#record_format
  def debug_table_column_types(columns) do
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

  def debug_mode? do
    debug = System.get_env("DEBUG_EX_SQLITE", "0") |> String.to_integer()

    debug == 1
  end
end
