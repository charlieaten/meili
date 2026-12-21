defmodule Meili.Index do
  @moduledoc """
  Optional Spark schema for a search index. The field order in
  searchable_attributes determines search priority. Source names are used
  on the wire. Sync restores omitted settings to the server defaults.
  All fields are searchable by default, none are filterable or sortable.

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
  """
  use Spark.Dsl, default_extensions: [extensions: [Meili.Index.Dsl]]
  alias Spark.Dsl.Extension

  defstruct [:uid, :schema]

  @impl Spark.Dsl
  def handle_before_compile(_) do
    quote do
      @definition Meili.Index.definition!(__MODULE__, @spark_dsl_config)
      defstruct Map.keys(@definition.fields)
      def __meili__, do: @definition
    end
  end

  @doc false
  def definition!(module, config) do
    uid = Extension.get_opt(config, [:index], :uid)
    key = Extension.get_opt(config, [:index], :primary_key)
    fields = Extension.get_entities(config, [:index])

    by_name =
      Map.new(fields, fn field ->
        source = to_string(field.source || field.name)

        geo? = field.type == :geo_point

        unless valid_path?(source) and geo? == (source == "_geo") do
          invalid!(
            module,
            [:index, field.name],
            "invalid source #{source}. Use :geo_point for _geo"
          )
        end

        {field.name, %{field | source: source}}
      end)

    unless valid_uid?(uid), do: invalid!(module, [:index, :uid], "expected a valid index UID")

    unless match?(%{type: type} when type in [:string, :integer], by_name[key]),
      do:
        invalid!(module, [:index, :primary_key], "declare a string or integer primary key field")

    if length(fields) != map_size(by_name) or
         length(Enum.uniq_by(Map.values(by_name), & &1.source)) != length(fields),
       do: invalid!(module, [:index], "duplicate field name or source")

    if String.contains?(by_name[key].source, "."),
      do: invalid!(module, [:index, :primary_key], "primary key must be a top-level field")

    sources = MapSet.new(by_name, fn {_, field} -> field.source end)

    for source <- sources,
        prefix <- Enum.drop(String.split(source, "."), -1) |> Enum.scan(&(&2 <> "." <> &1)),
        MapSet.member?(sources, prefix) do
      invalid!(module, [:index], "overlapping field sources #{prefix} and #{source}")
    end

    settings =
      for {option, wire} <- [
            searchable_attributes: :searchableAttributes,
            filterable_attributes: :filterableAttributes,
            sortable_attributes: :sortableAttributes
          ],
          names = Extension.get_opt(config, [:settings], option),
          not is_nil(names),
          into: %{} do
        sources =
          Enum.map(names, fn name ->
            case by_name[name] do
              nil -> invalid!(module, [:settings, option], "unknown field #{inspect(name)}")
              field -> field.source
            end
          end)

        {wire, sources}
      end

    defaults = %{searchableAttributes: ["*"], filterableAttributes: [], sortableAttributes: []}
    %{uid: uid, primary_key: key, fields: by_name, settings: Map.merge(defaults, settings)}
  end

  defp invalid!(module, path, message),
    do: raise(Spark.Error.DslError, module: module, path: path, message: message)

  @doc "Returns the wire settings for a declared index, preserving search priority."
  def settings(module), do: module.__meili__().settings

  @doc "The primary key as stored in Meili."
  def primary_key(module) do
    definition = module.__meili__()
    Map.fetch!(definition.fields, definition.primary_key).source
  end

  @doc false
  def new(index) do
    {schema, default} =
      if is_binary(index), do: {nil, index}, else: {index, index.__meili__().uid}

    unless valid_uid?(default), do: raise(ArgumentError, "invalid Meili index UID")
    %__MODULE__{uid: default, schema: schema}
  end

  @doc false
  def uid(%__MODULE__{schema: schema, uid: default}, indexes) do
    uid = Map.get(indexes, schema || default, default)
    unless valid_uid?(uid), do: raise(ArgumentError, "invalid Meili index UID")
    uid
  end

  defp valid_uid?(uid), do: is_binary(uid) and Regex.match?(~r/\A[a-zA-Z0-9_-]+\z/, uid)
  defp valid_path?(name), do: Regex.match?(~r/\A[\w-]+(?:\.[\w-]+)*\z/u, name)

  @doc false
  def field!(%__MODULE__{schema: nil}, name, _) do
    source = to_string(name)
    unless valid_path?(source), do: raise(ArgumentError, "invalid field #{inspect(name)}")
    %{source: source, type: :any}
  end

  def field!(%__MODULE__{schema: module}, name, setting) do
    definition = module.__meili__()

    field =
      definition.fields[name] ||
        raise ArgumentError, "unknown field #{inspect(name)} on #{inspect(module)}"

    if setting && field.source not in Map.fetch!(definition.settings, setting) do
      raise ArgumentError, "#{inspect(name)} is not listed in #{setting} on #{inspect(module)}"
    end

    field
  end
end
