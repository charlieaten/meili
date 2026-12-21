defmodule Meili do
  @moduledoc """
  Configure the endpoint and credentials in runtime.exs.

      config :meili, url: "https://search.example.com", api_key: System.fetch_env!("MEILI_API_KEY")

  Use an index module for typed hits or a UID for string-keyed documents.

      require Meili.Query, as: Query

      Meili.search!("shops", "coffee")
      Meili.search!(Shops, "coffee")

      Shops
      |> Query.search("coffee")
      |> Query.filter(rating >= 4.5)
      |> Query.limit(20)
      |> Meili.search!()

  Queries are immutable and don't perform I/O until search or multi_search.
  """
  alias Meili.{Client, Index, Query, SearchResult, Error}

  def search(%Query{index: index} = query) do
    client = Client.configured()
    uid = Index.uid(index, client.indexes)

    with {:ok, body} <-
           Client.request(client, :post, "/indexes/#{uid}/search", Query.to_params(query)) do
      SearchResult.decode(body, index)
    end
  end

  def search(index, term) when is_binary(term), do: search(Query.search(index, term))
  def search!(query), do: unwrap(search(query))
  def search!(index, term) when is_binary(term), do: unwrap(search(index, term))

  def multi_search([%Query{} | _] = queries) do
    client = Client.configured()

    params =
      Enum.map(queries, fn query ->
        Map.put(Query.to_params(query), :indexUid, Index.uid(query.index, client.indexes))
      end)

    with {:ok, body} <- Client.request(client, :post, "/multi-search", %{queries: params}) do
      case body do
        %{"results" => results} when is_list(results) and length(results) == length(queries) ->
          Enum.zip(queries, results)
          |> Enum.reduce_while({:ok, []}, fn {query, result}, {:ok, acc} ->
            case SearchResult.decode(result, query.index) do
              {:ok, decoded} -> {:cont, {:ok, [decoded | acc]}}
              error -> {:halt, error}
            end
          end)
          |> case do
            {:ok, decoded} -> {:ok, Enum.reverse(decoded)}
            error -> error
          end

        _ ->
          {:error, %Error{message: "Invalid Meili multi-search response"}}
      end
    end
  end

  def multi_search!(queries), do: unwrap(multi_search(queries))

  @doc "Queue a complete replacement from an index struct."
  def index(%schema{} = document), do: index(schema, document)

  @doc "Queue one or more replacements. Omitted fields are removed from existing documents."
  def index(schema, documents),
    do: Meili.Document.write(Client.configured(), schema, documents, :post)

  def index!(document), do: unwrap(index(document))
  def index!(schema, documents), do: unwrap(index(schema, documents))

  @doc "Queue partial upserts using plain maps. Omitted fields are preserved and nil writes null."
  def update(schema, maps), do: Meili.Document.write(Client.configured(), schema, maps, :put)
  def update!(schema, maps), do: unwrap(update(schema, maps))

  @doc "Queue deletion by primary key or list of primary keys."
  def delete(schema, ids), do: Meili.Document.delete(Client.configured(), schema, ids)
  def delete!(schema, ids), do: unwrap(delete(schema, ids))

  @doc "Stream index structs in order, awaiting each batch before consuming the next."
  def index_all(documents), do: index_all(documents, [])
  def index_all(schema, documents) when is_atom(schema), do: index_all(schema, documents, [])
  def index_all(documents, opts), do: index_all(nil, documents, opts)

  @doc """
  Replace documents from an enumerable of maps or structs. Defaults to 500
  documents per batch and 30,000 ms polling timeout per task. Stops at the first
  failed batch. Previously completed batches remain indexed. Exceptions in
  user-provided streams propagate. Documents absent from the stream are retained.
  """
  def index_all(schema, documents, opts), do: Meili.Ingestion.run(schema, documents, opts)
  def index_all!(documents), do: unwrap(index_all(documents))
  def index_all!(first, second), do: unwrap(index_all(first, second))
  def index_all!(schema, documents, opts), do: unwrap(index_all(schema, documents, opts))

  @doc "Fetch a task by numeric UID."
  def get_task(uid), do: Meili.Task.get(Client.configured(), uid)
  def get_task!(uid), do: unwrap(get_task(uid))

  @doc "Poll a submitted task to completion. The timeout is in milliseconds."
  def await(task, opts \\ []), do: Meili.Task.await(Client.configured(), task, opts)
  def await!(task, opts \\ []), do: unwrap(await(task, opts))

  @doc "Fetch the remote settings as a string-keyed map."
  defdelegate get_settings(schema), to: Meili.Settings, as: :get
  def get_settings!(schema), do: unwrap(get_settings(schema))

  @doc "Preview changes to searchable, filterable and sortable attributes, including defaults."
  defdelegate diff_settings(schema), to: Meili.Settings, as: :diff
  def diff_settings!(schema), do: unwrap(diff_settings(schema))

  @doc "Queue changed settings only. Returns {:ok, :unchanged} when already in sync."
  defdelegate sync_settings(schema), to: Meili.Settings, as: :sync
  def sync_settings!(schema), do: unwrap(sync_settings(schema))

  @doc "Create a missing index, verify its primary key and wait for declared settings to sync."
  def ensure_index(schema, opts \\ []), do: Meili.Settings.ensure(schema, opts)
  def ensure_index!(schema, opts \\ []), do: unwrap(ensure_index(schema, opts))

  defp unwrap({:ok, value}), do: value
  defp unwrap({:error, error}), do: raise(error)
end
