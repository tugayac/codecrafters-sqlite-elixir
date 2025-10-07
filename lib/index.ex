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
end
