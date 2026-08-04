defmodule JokenJwks.Cache.Table do
  @moduledoc """
  One table instance stores JWK Set candidates for one cache source.
  """

  alias JokenJwks.{Cache, Candidate}

  @type t :: Cache.source()

  @doc "Creates a named table owned by the calling process."
  @spec new(Cache.source()) :: t()
  def new(name) do
    :ets.new(name, [
      :named_table,
      :set,
      :protected,
      read_concurrency: true
    ])
  end

  @doc "Returns the candidate list for a kid."
  @spec lookup(t(), kid :: String.t()) ::
          {:ok, nonempty_list(Candidate.t())}
          | :not_found
          | :table_unavailable
  def lookup(table, kid) do
    case :ets.lookup(table, kid) do
      [{^kid, candidates}] -> {:ok, candidates}
      [] -> :not_found
    end
  rescue
    ArgumentError -> :table_unavailable
  end

  @doc "Replaces the complete stored candidate set."
  @spec replace(t(), [Candidate.t()]) :: :ok
  def replace(table, candidates) do
    rows =
      candidates
      |> Enum.group_by(& &1.kid)
      |> Map.to_list()

    replace_rows(table, rows)
  end

  @doc "Removes all candidates."
  @spec clear(t()) :: :ok
  def clear(table) do
    true = :ets.delete_all_objects(table)
    :ok
  end

  defp replace_rows(table, []) do
    clear(table)
  end

  defp replace_rows(table, rows) do
    previous_kids = :ets.select(table, [{{:"$1", :_}, [], [:"$1"]}])
    updated_kids = rows |> Enum.map(&elem(&1, 0)) |> MapSet.new()

    true = :ets.insert(table, rows)

    for kid <- previous_kids, not MapSet.member?(updated_kids, kid) do
      :ets.delete(table, kid)
    end

    :ok
  end
end
