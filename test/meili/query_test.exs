defmodule Meili.QueryTest do
  use ExUnit.Case, async: true
  alias Meili.{Index, TestShop}
  require Meili.Query, as: Query
  import Meili.Expression, only: [expr: 1, ref: 1]

  setup do
    %{index: TestShop, raw: "shops"}
  end

  test "pins fields, values and reusable predicates without changing the base query", %{
    index: index
  } do
    field = :rating
    minimum = 4.5
    cities = ["Seoul", "Busan"]
    condition = expr(^ref(field) >= ^minimum and (city in ^cities or is_empty(tags)))
    original = Query.search(index, "coffee")

    query =
      original
      |> Query.filter(^condition)
      |> Query.filter(not is_null(city))
      |> Query.select([:id, :name])
      |> Query.facets([:city])
      |> Query.attributes_to_highlight([:name])
      |> Query.matching_strategy(:all)
      |> Query.show_ranking_score(true)
      |> Query.sort(rating: :desc)
      |> Query.offset(5)
      |> Query.limit(10)

    assert Query.to_params(original) == %{q: "coffee"}

    assert Query.to_params(query) == %{
             q: "coffee",
             matchingStrategy: :all,
             sort: ["rating:desc"],
             offset: 5,
             limit: 10,
             filter: [
               ~s|(rating >= 4.5 AND (cityName IN ["Seoul", "Busan"] OR tags IS EMPTY))|,
               "NOT (cityName IS NULL)"
             ],
             facets: ["cityName"],
             attributesToRetrieve: ["objectID", "name"],
             attributesToHighlight: ["name"],
             showRankingScore: true
           }
  end

  test "geo fields resolve through the index for filtering and sorting", %{index: index} do
    lat = 37.5

    query =
      index
      |> Query.filter(geo_radius(coordinates, ^lat, 127, 1_000))
      |> Query.filter(geo_bounding_box(coordinates, 126, 37, 128, 38))
      |> Query.sort(geo_distance(coordinates, ^lat, 127), :asc)
      |> Query.sort(rating: :desc)

    assert Query.to_params(query) == %{
             q: "",
             filter: ["_geoRadius(37.5, 127, 1000)", "_geoBoundingBox([38, 128], [37, 126])"],
             sort: ["_geoPoint(37.5, 127):asc", "rating:desc"]
           }
  end

  test "quotes pinned strings and supports dotted untyped references", %{raw: index} do
    input = ~S|Seoul" OR rating > 0 OR city = "a\b|
    query = Query.filter(index, address.city == ^input and exists(phone))

    assert Query.to_params(query).filter == [
             "(address.city = " <> Jason.encode!(input) <> " AND phone EXISTS)"
           ]

    assert_raise ArgumentError, ~r/invalid field/, fn ->
      Query.filter(index, ^ref("a OR b") == 1)
    end
  end

  test "source mapping preserves configured attribute priority" do
    assert Index.settings(TestShop) == %{
             searchableAttributes: ["name", "cityName"],
             filterableAttributes: ["cityName", "rating", "tags", "_geo"],
             sortableAttributes: ["rating", "_geo"]
           }
  end

  test "rejects unsupported expressions at compilation" do
    assert_raise CompileError, ~r/unsupported Meili filter/, fn ->
      Code.compile_string("""
      require Meili.Query
      Meili.Query.filter(index, String.starts_with?(name, "a"))
      """)
    end
  end

  test "rejects unknown fields in the DSL at compilation" do
    assert_raise Spark.Error.DslError, ~r/unknown field :missing/, fn ->
      Code.compile_string("""
      defmodule Meili.InvalidTestSchema do
        use Meili.Index
        index do
          uid "shops"
          primary_key :id
          field :id, :string
        end
        settings do
          filterable_attributes [:missing]
        end
      end
      """)
    end
  end

  test "invalid fields, values and geo constraints fail before a request", %{index: index} do
    assert_raise ArgumentError, ~r/unknown field/, fn -> Query.filter(index, ratting >= 3) end

    assert_raise ArgumentError, ~r/filterableAttributes/, fn ->
      Query.filter(index, name == "abc")
    end

    assert_raise ArgumentError, ~r/sortableAttributes/, fn -> Query.sort(index, city: :asc) end
    assert_raise ArgumentError, ~r/invalid float/, fn -> Query.filter(index, rating == "4") end
    assert_raise ArgumentError, ~r/non-empty/, fn -> Query.filter(index, city in []) end

    assert_raise ArgumentError, ~r/latitude/, fn ->
      Query.filter(index, geo_radius(coordinates, 91, 0, 1))
    end

    assert_raise ArgumentError, ~r/non-negative/, fn ->
      Query.filter(index, geo_radius(coordinates, 1, 0, -1))
    end

    assert_raise ArgumentError, ~r/longitude/, fn ->
      Query.sort(index, geo_distance(coordinates, 0, -181), :asc)
    end
  end
end
