defmodule Meili.Document do
  @moduledoc false
  alias Meili.{Error, Index, Index.Field, Task}

  def write(client, schema, input, method) do
    definition = schema.__meili__()
    uid = Index.uid(Index.new(schema), client.indexes)
    key = Index.primary_key(schema)

    with {:ok, documents} <- encode_all(schema, definition, List.wrap(input), method) do
      Task.submit(client, method, "/indexes/#{uid}/documents?primaryKey=#{key}", documents)
    end
  end

  def delete(client, schema, input) do
    definition = schema.__meili__()
    uid = Index.uid(Index.new(schema), client.indexes)
    ids = List.wrap(input)

    if ids != [] and Enum.all?(ids, &valid_id?(definition, &1)) do
      Task.submit(client, :post, "/indexes/#{uid}/documents/delete-batch", ids)
    else
      invalid("Expected valid #{inspect(definition.primary_key)} values for #{inspect(schema)}")
    end
  end

  defp encode_all(_, _, [], _), do: invalid("Expected at least one document")

  defp encode_all(schema, definition, docs, method) do
    Enum.reduce_while(docs, {:ok, []}, fn doc, {:ok, acc} ->
      case encode(schema, definition, doc, method) do
        {:ok, encoded} -> {:cont, {:ok, [encoded | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, encoded} -> {:ok, Enum.reverse(encoded)}
      error -> error
    end
  end

  defp encode(schema, definition, %schema{} = doc, :post) do
    encode(schema, definition, Map.from_struct(doc), :post)
  end

  defp encode(_, _, doc, :put) when is_struct(doc),
    do: invalid("Partial updates require a plain map containing only the fields to update")

  defp encode(schema, definition, doc, _) when is_map(doc) and not is_struct(doc) do
    if valid_id?(definition, Map.get(doc, definition.primary_key)) do
      Enum.reduce_while(doc, {:ok, %{}}, fn {name, value}, {:ok, acc} ->
        case Map.fetch(definition.fields, name) do
          :error ->
            {:halt, invalid("Unknown field #{inspect(name)} on #{inspect(schema)}")}

          {:ok, field} ->
            if is_nil(value) or Field.valid?(field.type, value) do
              path = Enum.map(String.split(field.source, "."), &Access.key(&1, %{}))
              {:cont, {:ok, put_in(acc, path, value)}}
            else
              {:halt,
               invalid(
                 "Invalid #{inspect(name)} on #{inspect(schema)}, expected #{inspect(field.type)}"
               )}
            end
        end
      end)
    else
      invalid(
        "Missing or invalid primary key #{inspect(definition.primary_key)} on #{inspect(schema)}"
      )
    end
  end

  defp encode(schema, _, _, _), do: invalid("Expected a map or a #{inspect(schema)} struct")

  defp valid_id?(definition, id) do
    Field.valid?(definition.fields[definition.primary_key].type, id) and
      (is_integer(id) or Regex.match?(~r/\A[a-zA-Z0-9_-]+\z/, id))
  end

  defp invalid(message), do: {:error, %Error{message: message, reason: :invalid_document}}
end
