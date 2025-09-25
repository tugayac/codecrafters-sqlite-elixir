defmodule CLI do
  def main(args) do
    case args do
      [database_file_path, command] ->
        command(command, database_file_path: database_file_path)

      _ ->
        IO.puts("Usage: your_program <database_file> <command>")
    end
  end

  # Super useful website for grokking the SQLite file format:
  # https://www.sqlite.org/fileformat.html
  defp command(".dbinfo", opts) do
    database_file_path = Keyword.fetch!(opts, :database_file_path)

    file = File.open!(database_file_path, [:read, :binary])

    # Skip the first 16 bytes of the header
    :file.position(file, 16)
    <<page_size::16>> = IO.binread(file, 2)
    IO.puts("database page size: #{page_size}")

    :file.position(file, 103)
    <<num_tables::16>> = IO.binread(file, 2)
    IO.puts("number of tables: #{num_tables}")
  end
end
