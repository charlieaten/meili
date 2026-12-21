# Meili

An Elixir client for Meilisearch with composable queries, optional Spark
index definitions and streaming document ingestion. HTTP requests use Req.

## Getting started

For local development alongside a consuming Mix project, add
`{:meili, path: "../meili"}` to its dependencies and run `mix deps.get`.
Configure the endpoint once in the consuming application's `config/runtime.exs`.

```elixir
config :meili,
  url: System.fetch_env!("MEILI_URL"),
  api_key: System.fetch_env!("MEILI_API_KEY")
```

The default URL is `http://127.0.0.1:7700`. You can omit the key for a local
server without authentication. A string UID returns string-keyed hits.

```elixir
{:ok, result} = Meili.search("shops", "coffee")
result.hits
```

## Define an index

A schema gives you typed hits, field validation and a shared mapping for
queries, settings and writes. Defining the module performs no HTTP requests.

```elixir
defmodule Shops do
  use Meili.Index

  index do
    uid "shops"
    primary_key :id

    field :id, :string
    field :name, :string
    field :rating, :float

    field :coordinates, :geo_point do
      source :_geo
    end
  end

  settings do
    searchable_attributes [:name]
    filterable_attributes [:rating, :coordinates]
    sortable_attributes [:coordinates]
  end
end
```

Use `indexes: %{Shops => "shops_preview"}` in the application configuration to
override a schema's UID for a deployment.

## Prepare the index and write documents

```elixir
Meili.ensure_index!(Shops)

%Shops{
  id: "shop_1",
  name: "Coffee House",
  rating: 4.7,
  coordinates: %{lat: 37.54, lng: 127.05}
}
|> Meili.index!()
|> Meili.await!()
```

`ensure_index!/1` creates a missing index, checks its primary key and waits
for settings changes. Preview changes with `Meili.diff_settings!(Shops)`.
Syncing restores omitted searchable attributes to `["*"]` and omitted filterable
and sortable attributes to `[]`. Other remote settings are left alone.

Single writes return a queued task. The bang suffix raises on errors.
Call `await!/1` to wait for completion and surface server-side failures.
Use plain maps for partial updates so omitted fields remain unchanged.

```elixir
Meili.update!(Shops, %{id: "shop_1", rating: 4.9}) |> Meili.await!()
```

`Meili.index_all!(Shops, documents, batch_size: 500)` accepts a lazy enumerable
of maps or structs. It waits for each batch before consuming the next. Each
document replaces its prior contents. IDs absent from the stream remain indexed.

## Search

```elixir
require Meili.Query, as: Query

minimum = 4.5

query =
  Shops
  |> Query.search("coffee")
  |> Query.filter(rating >= ^minimum)
  |> Query.filter(geo_radius(coordinates, 37.54, 127.05, 1_000))
  |> Query.sort(geo_distance(coordinates, 37.54, 127.05), :asc)
  |> Query.limit(10)

Query.to_params(query)
Meili.search!(query).hits
Meili.multi_search!([query, Query.search("products", "tea")])
```

Pin runtime values with `^`. Geo distances are in meters. Sort priority
depends on the index's ranking rules.

## Development

Run `mix deps.get`, then `mix precommit` to compile, check formatting and run
the tests. The suite uses Req.Test and runs without a Meilisearch server.

See the [design notes](docs/roadmap.md) for proposed future APIs.
