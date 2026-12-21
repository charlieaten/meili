defmodule Meili.Expression do
  @moduledoc """
  Filter grammar for Meili.Query. Field references are bare names or
  dotted paths. Pin runtime values with ^. Arbitrary function calls are never
  executed as part of the expression language.
  """
  alias Meili.Index
  alias Meili.Index.Field

  @operators %{==: "=", !=: "!=", >: ">", >=: ">=", <: "<", <=: "<=", in: "IN"}
  @tests %{exists: "EXISTS", is_null: "IS NULL", is_empty: "IS EMPTY"}

  defmacro expr(expression), do: build(expression, __CALLER__)

  @doc "A dynamic field, used as ^ref(name) inside an expression."
  def ref(name) when is_atom(name) or is_binary(name), do: {:ref, name}

  @doc false
  def field_name!({:ref, name}), do: name
  def field_name!(_), do: raise(ArgumentError, "pin a field with ^ref(name)")

  @doc false
  def build({op, _, [a, b]}, env) when op in [:and, :or] do
    quote do: {unquote(op), unquote(build(a, env)), unquote(build(b, env))}
  end

  def build({:not, _, [expr]}, env), do: quote(do: {:not, unquote(build(expr, env))})

  def build({op, _, [field, value]}, env) when is_map_key(@operators, op) do
    quote do: {unquote(op), unquote(ref(field, env)), unquote(literal(value, env))}
  end

  def build({op, _, [field]}, env) when is_map_key(@tests, op) do
    quote do: {unquote(op), unquote(ref(field, env))}
  end

  def build({:geo_radius, _, [field, lat, lng, meters]}, env) do
    quote do:
            {:geo_radius, unquote(ref(field, env)), unquote(literal(lat, env)),
             unquote(literal(lng, env)), unquote(literal(meters, env))}
  end

  def build({:geo_bounding_box, _, [field, w, s, e, n]}, env) do
    quote do:
            {:geo_bounding_box, unquote(ref(field, env)), unquote(literal(w, env)),
             unquote(literal(s, env)), unquote(literal(e, env)), unquote(literal(n, env))}
  end

  def build({:^, _, [expr]}, _), do: expr
  def build(other, env), do: invalid!(env, other, "unsupported Meili filter")

  @doc false
  def build_sort({:geo_distance, _, [field, lat, lng]}, env) do
    quote do:
            {:geo_distance, unquote(ref(field, env)), unquote(literal(lat, env)),
             unquote(literal(lng, env))}
  end

  def build_sort(other, env),
    do: invalid!(env, other, "expected geo_distance(field, latitude, longitude)")

  defp ref({:^, _, [value]}, _), do: quote(do: Meili.Expression.field_name!(unquote(value)))
  defp ref({name, _, context}, _) when is_atom(name) and is_atom(context), do: name

  defp ref({{:., _, [base, key]}, meta, []} = ast, env) when is_atom(key) do
    if meta[:no_parens] != true, do: invalid!(env, ast, "expected a dotted field")
    to_string(ref(base, env)) <> "." <> Atom.to_string(key)
  end

  defp ref(other, env), do: invalid!(env, other, "expected a field reference")

  defp literal({:^, _, [value]}, _), do: value
  defp literal({:-, _, [n]}, _) when is_number(n), do: -n
  defp literal(value, _) when is_binary(value) or is_number(value) or is_atom(value), do: value
  defp literal(values, env) when is_list(values), do: Enum.map(values, &literal(&1, env))

  defp literal(other, env),
    do: invalid!(env, other, "expected a literal or pinned value (^value)")

  defp invalid!(env, ast, reason) do
    raise CompileError,
      file: env.file,
      line: env.line,
      description: "#{reason}: #{Macro.to_string(ast)}"
  end

  @doc false
  def render(index, {op, a, b}) when op in [:and, :or] do
    operator = if op == :and, do: "AND", else: "OR"
    "(#{render(index, a)} #{operator} #{render(index, b)})"
  end

  def render(index, {:not, expr}), do: "NOT (#{render(index, expr)})"

  def render(index, {op, name}) when is_map_key(@tests, op) do
    field = Index.field!(index, name, :filterableAttributes)
    "#{field.source} #{@tests[op]}"
  end

  def render(index, {op, name, value}) when is_map_key(@operators, op) do
    field = Index.field!(index, name, :filterableAttributes)

    if field.source == "_geo",
      do: raise(ArgumentError, "use geo_radius or geo_bounding_box for _geo")

    "#{field.source} #{@operators[op]} " <> operand(op, field, value)
  end

  def render(index, {:geo_radius, name, lat, lng, radius}) do
    geo!(index, name, :filterableAttributes, lat, lng)

    unless is_number(radius) and radius >= 0,
      do: raise(ArgumentError, "expected non-negative radius in meters")

    "_geoRadius(#{lat}, #{lng}, #{radius})"
  end

  def render(index, {:geo_bounding_box, name, w, s, e, n}) do
    geo!(index, name, :filterableAttributes, s, w)
    geo!(index, name, :filterableAttributes, n, e)
    if n < s, do: raise(ArgumentError, "north must be at least south")
    "_geoBoundingBox([#{n}, #{e}], [#{s}, #{w}])"
  end

  def render(_, _), do: raise(ArgumentError, "expected a Meili expression")

  defp operand(:in, field, [_ | _] = values),
    do: "[" <> Enum.map_join(values, ", ", &scalar(field, &1)) <> "]"

  defp operand(:in, _, _), do: raise(ArgumentError, "IN requires a non-empty list")

  defp operand(op, _, value) when op in [:>, :>=, :<, :<=] and not is_number(value),
    do: raise(ArgumentError, "range comparisons require numbers")

  defp operand(_, field, value), do: scalar(field, value)

  defp scalar(%{type: {:array, type}} = field, value), do: scalar(%{field | type: type}, value)

  defp scalar(field, value) do
    value =
      if is_atom(value) and value not in [nil, true, false],
        do: Atom.to_string(value),
        else: value

    unless (is_number(value) or is_binary(value) or is_boolean(value)) and
             (field.type == :any or Field.valid?(field.type, value)) do
      raise ArgumentError,
            "invalid #{field.type} filter value for #{field.source}. Use is_null for nulls"
    end

    Jason.encode!(value)
  end

  @doc false
  def sort(index, {:geo_distance, name, lat, lng}, direction) when direction in [:asc, :desc] do
    geo!(index, name, :sortableAttributes, lat, lng)
    "_geoPoint(#{lat}, #{lng}):#{direction}"
  end

  def sort(index, name, direction)
      when direction in [:asc, :desc] and (is_atom(name) or is_binary(name)) do
    field = Index.field!(index, name, :sortableAttributes)
    if field.source == "_geo", do: raise(ArgumentError, "use geo_distance for _geo")
    "#{field.source}:#{direction}"
  end

  def sort(_, _, _), do: raise(ArgumentError, "expected a field and :asc or :desc")

  defp geo!(index, name, setting, lat, lng) do
    unless Index.field!(index, name, setting).source == "_geo",
      do: raise(ArgumentError, "expected a field mapped to _geo")

    unless Field.valid_point?(lat, lng),
      do: raise(ArgumentError, "expected latitude in -90..90 and longitude in -180..180")
  end
end
