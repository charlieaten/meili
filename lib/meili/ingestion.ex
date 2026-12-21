defmodule Meili.Ingestion do
  @moduledoc false
  alias Meili.{Client, Document, Error, IngestionResult, Task}

  def run(schema, enumerable, opts) do
    {size, opts} = Keyword.pop(opts, :batch_size, 500)
    opts = Task.validate_opts!(opts)

    unless is_integer(size) and size > 0,
      do: raise(ArgumentError, "batch_size must be a positive integer")

    client = Client.configured()
    started = System.monotonic_time(:millisecond)

    enumerable
    |> Stream.chunk_every(size)
    |> Enum.reduce_while({schema, %IngestionResult{}}, fn batch, {schema, result} ->
      with {:ok, schema} <- infer(schema, hd(batch)),
           {:ok, task} <- Document.write(client, schema, batch, :post),
           {:ok, _} <- Task.await(client, task, opts) do
        {:cont,
         {schema,
          %{result | documents: result.documents + length(batch), batches: result.batches + 1}}}
      else
        {:error, error} ->
          number = result.batches + 1

          message =
            "Batch #{number} failed after #{result.documents} confirmed documents. #{error.message}"

          {:halt,
           {:error, %{error | message: message, batch: number, documents: result.documents}}}
      end
    end)
    |> case do
      {:error, _} = error -> error
      {_, result} -> {:ok, %{result | duration_ms: System.monotonic_time(:millisecond) - started}}
    end
  end

  defp infer(nil, %schema{}) do
    if function_exported?(schema, :__meili__, 0), do: {:ok, schema}, else: missing_schema()
  end

  defp infer(nil, _), do: missing_schema()
  defp infer(schema, _), do: {:ok, schema}

  defp missing_schema,
    do: {:error, %Error{message: "Expected index structs or an explicit index module"}}
end
