defmodule Meili.Index.Dsl do
  @moduledoc false
  alias Spark.Dsl.{Entity, Section}

  @scalar {:in, [:string, :integer, :float, :boolean, :map, :geo_point]}
  @field %Entity{
    name: :field,
    identifier: :name,
    target: Meili.Index.Field,
    args: [:name, :type],
    schema: [
      name: [type: :atom, required: true],
      type: [type: {:or, [@scalar, {:tuple, [{:in, [:array]}, @scalar]}]}, required: true],
      source: [type: {:or, [:string, :atom]}]
    ]
  }

  @index %Section{
    name: :index,
    schema: [uid: [type: :string, required: true], primary_key: [type: :atom, required: true]],
    entities: [@field]
  }
  @settings %Section{
    name: :settings,
    schema: [
      searchable_attributes: [type: {:list, :atom}],
      filterable_attributes: [type: {:list, :atom}],
      sortable_attributes: [type: {:list, :atom}]
    ]
  }
  use Spark.Dsl.Extension, sections: [@index, @settings]
end
