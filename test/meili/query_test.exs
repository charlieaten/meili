defmodule Meili.QueryTest do
  use ExUnit.Case, async: true
  alias Meili.{Index, TestShop}

  test "source mapping preserves configured attribute priority" do
    assert Index.settings(TestShop) == %{
             searchableAttributes: ["name", "cityName"],
             filterableAttributes: ["cityName", "rating", "tags", "_geo"],
             sortableAttributes: ["rating", "_geo"]
           }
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
end
