defmodule Meili.Query do
  @moduledoc """
  Immutable search requests. Filter calls are ANDed. Build reusable filters
  with Meili.Expression.expr/1 and pin them inside filter/2.

      import Meili.Expression, only: [expr: 1, ref: 1]
      require Meili.Query, as: Query

      category = expr(category in ["cafe", "bakery"])
      index
      |> Query.search("coffee")
      |> Query.filter(^category and rating >= ^minimum)
      |> Query.filter(geo_radius(coordinates, ^lat, ^lng, 1000))
      |> Query.sort(geo_distance(coordinates, ^lat, ^lng), :asc)
      |> Query.limit(10)
      |> Meili.search()

  Sort precedence relative to relevance is controlled by the index ranking rules.
  geo_bounding_box uses west, south, east, north order. Distances are in meters.
  """
  alias Meili.{Expression, Index}

  @enforce_keys [:index]
  defstruct [:index, q: "", filters: [], sorts: [], options: %{}]

  @doc "Start from an index module or UID."
  def new(input) when is_atom(input) or is_binary(input), do: new(Index.new(input))
  def new(%Index{} = index), do: %__MODULE__{index: index}
  def new(%__MODULE__{} = query), do: query

  def search(input, term) when is_binary(term), do: %{new(input) | q: term}

  defmacro filter(input, expression) do
    quote do
      Meili.Query.add_filter(
        unquote(input),
        unquote(Expression.build(expression, __CALLER__))
      )
    end
  end

  def add_filter(input, expression) do
    query = new(input)
    filter = Expression.render(query.index, expression)
    %{query | filters: query.filters ++ [filter]}
  end

  def sort(input, fields) when is_list(fields) do
    Enum.reduce(fields, new(input), fn {name, dir}, query -> add_sort(query, name, dir) end)
  end

  defmacro sort(input, expression, direction) do
    quote do
      Meili.Query.add_sort(
        unquote(input),
        unquote(Expression.build_sort(expression, __CALLER__)),
        unquote(direction)
      )
    end
  end

  @doc false
  def add_sort(input, expression, direction) do
    query = new(input)
    sort = Expression.sort(query.index, expression, direction)
    %{query | sorts: query.sorts ++ [sort]}
  end

  def limit(input, value) when is_integer(value) and value >= 0, do: option(input, :limit, value)

  def limit(_, _), do: raise(ArgumentError, "limit must be a non-negative integer")

  def offset(input, value) when is_integer(value) and value >= 0,
    do: option(input, :offset, value)

  def offset(_, _), do: raise(ArgumentError, "offset must be a non-negative integer")

  def matching_strategy(input, value) when value in [:all, :last, :frequency],
    do: option(input, :matchingStrategy, value)

  def matching_strategy(_, _), do: raise(ArgumentError, "expected :all, :last or :frequency")

  def show_ranking_score(input, value) when is_boolean(value),
    do: option(input, :showRankingScore, value)

  def select(input, fields), do: attributes(input, :attributesToRetrieve, fields, nil)
  def facets(input, fields), do: attributes(input, :facets, fields, :filterableAttributes)

  def attributes_to_highlight(input, fields),
    do: attributes(input, :attributesToHighlight, fields, nil)

  defp attributes(input, key, fields, setting) when is_list(fields) do
    query = new(input)
    option(query, key, Enum.map(fields, &Index.field!(query.index, &1, setting).source))
  end

  defp option(input, key, value) do
    query = new(input)
    %{query | options: Map.put(query.options, key, value)}
  end

  @doc "Preview the search request without sending it or exposing client credentials."
  def to_params(%__MODULE__{} = query) do
    query.options
    |> Map.put(:q, query.q)
    |> put_list(:filter, query.filters)
    |> put_list(:sort, query.sorts)
  end

  defp put_list(params, _, []), do: params
  defp put_list(params, key, items), do: Map.put(params, key, items)
end
