defmodule Meili.TestShop do
  use Meili.Index

  index do
    uid "shops"
    primary_key :id

    field :id, :string do
      source :objectID
    end

    field :name, :string
    field :rating, :float
    field :tags, {:array, :string}

    field :city, :string do
      source "cityName"
    end

    field :coordinates, :geo_point do
      source :_geo
    end
  end

  settings do
    searchable_attributes [:name, :city]
    filterable_attributes [:city, :rating, :tags, :coordinates]
    sortable_attributes [:rating, :coordinates]
  end
end
