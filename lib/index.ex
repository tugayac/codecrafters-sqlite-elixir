defmodule Index do
  @moduledoc """
  A virtual representation of an index in the SQLite database.
  """

  defmodule Metadata do
    @type t :: %__MODULE__{
            index_name: String.t()
          }

    @enforce_keys [:index_name]
    defstruct [:index_name]
  end

  @enforce_keys [:metadata, :search_key, :target_column]
  defstruct [:metadata, :search_key, :target_column, :candidate_row_ids]

  @type t :: %__MODULE__{
          metadata: Metadata.t(),
          search_key: String.t()
        }

  def new do
    %__MODULE__{
      metadata: %Metadata{index_name: ""},
      search_key: nil,
      target_column: nil,
      candidate_row_ids: []
    }
  end

  def set_index_name(%__MODULE__{} = index, index_name) do
    %__MODULE__{
      index
      | metadata: %Metadata{index.metadata | index_name: index_name}
    }
  end

  def set_search_key(%__MODULE__{} = index, search_key) do
    %__MODULE__{index | search_key: search_key}
  end

  def set_target_column(%__MODULE__{} = index, column_name) do
    %__MODULE__{index | target_column: column_name}
  end

  def add_candidate_row_id(%__MODULE__{} = index, row_id) do
    updated_row_ids = [row_id | index.candidate_row_ids]
    %__MODULE__{index | candidate_row_ids: updated_row_ids}
  end

  @doc """
  Finds all candidate row IDs that match the given function and removes them from the
  candidate_row_ids list, returning the found row IDs.
  """
  @spec find_all_and_remove_candidate_row_ids(t(), (non_neg_integer() -> boolean())) ::
          {t(), [integer()]}
  def find_all_and_remove_candidate_row_ids(%__MODULE__{} = index, fun) do
    {_, not_matched, found, _} =
      Enum.reduce(index.candidate_row_ids, {index, [], [], index.candidate_row_ids}, fn
        _, {index, not_matched, found, [row_id | rest]} ->
          if fun.(row_id) do
            {index, not_matched, [row_id | found], rest}
          else
            {index, [row_id | not_matched], found, rest}
          end
      end)

    {
      %__MODULE__{index | candidate_row_ids: Enum.reverse(not_matched)},
      Enum.reverse(found)
    }
  end
end
