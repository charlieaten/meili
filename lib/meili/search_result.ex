defmodule Meili.SearchResult do
  @moduledoc """
  A ranked window of hits. Estimated totals remain estimates. The untouched
  response in raw retains highlights, per-hit metadata and additional fields.
  """
  alias Meili.{Error, Index.Field}

  defstruct [
    :hits,
    :query,
    :estimated_total_hits,
    :processing_time_ms,
    :limit,
    :offset,
    :facet_distribution,
    :facet_stats,
    :raw
  ]

  @doc false
  def decode(%{"hits" => hits} = raw, index) when is_list(hits) do
    with {:ok, records} <- records(hits, index.schema) do
      {:ok,
       %__MODULE__{
         hits: records,
         query: raw["query"],
         estimated_total_hits: raw["estimatedTotalHits"],
         processing_time_ms: raw["processingTimeMs"],
         limit: raw["limit"],
         offset: raw["offset"],
         facet_distribution: raw["facetDistribution"],
         facet_stats: raw["facetStats"],
         raw: raw
       }}
    end
  end

  def decode(_, _), do: {:error, %Error{message: "Invalid Meili search response"}}

  defp records(hits, schema) do
    Enum.reduce_while(hits, {:ok, []}, fn hit, {:ok, records} ->
      case record(hit, schema) do
        {:ok, record} -> {:cont, {:ok, [record | records]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, records} -> {:ok, Enum.reverse(records)}
      error -> error
    end
  end

  defp record(hit, _) when not is_map(hit),
    do: {:error, %Error{message: "Invalid Meili hit"}}

  defp record(hit, nil), do: {:ok, hit}

  defp record(hit, schema) do
    Enum.reduce_while(schema.__meili__().fields, {:ok, struct(schema)}, fn {name, field},
                                                                           {:ok, record} ->
      value = get_in(hit, String.split(field.source, "."))

      if is_nil(value) or Field.valid?(field.type, value) do
        {:cont, {:ok, Map.put(record, name, value)}}
      else
        {:halt,
         {:error, %Error{message: "Invalid #{field.source} in #{inspect(schema)} search hit"}}}
      end
    end)
  end
end
