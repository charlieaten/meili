defmodule Meili.Index.Field do
  @moduledoc false
  defstruct [:__spark_metadata__, :__identifier__, :name, :type, :source]

  def valid?(:string, value), do: is_binary(value)
  def valid?(:integer, value), do: is_integer(value)
  def valid?(:float, value), do: is_number(value)
  def valid?(:boolean, value), do: is_boolean(value)
  def valid?(:map, value), do: is_map(value)
  def valid?(:geo_point, %{lat: lat, lng: lng}), do: valid_point?(lat, lng)
  def valid?(:geo_point, %{"lat" => lat, "lng" => lng}), do: valid_point?(lat, lng)

  def valid?({:array, type}, values) when is_list(values),
    do: Enum.all?(values, &(is_nil(&1) or valid?(type, &1)))

  def valid?(_, _), do: false

  def valid_point?(lat, lng),
    do:
      is_number(lat) and lat >= -90 and lat <= 90 and is_number(lng) and lng >= -180 and
        lng <= 180
end
