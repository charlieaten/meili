defmodule Meili.DefaultIndex do
  use Meili.Index

  index do
    uid "default"
    primary_key :id
    field :id, :integer

    field :city, :string do
      source "address.city"
    end
  end
end
