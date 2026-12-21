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

  Queries are immutable and don't perform I/O until search.
  """
  alias Meili.{Client, Index, Query, SearchResult}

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

  defp unwrap({:ok, value}), do: value
  defp unwrap({:error, error}), do: raise(error)
end
