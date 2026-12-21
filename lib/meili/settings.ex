defmodule Meili.Settings do
  @moduledoc false
  alias Meili.{Client, Index, Task, Error}

  @keys %{
    searchableAttributes: :searchable_attributes,
    filterableAttributes: :filterable_attributes,
    sortableAttributes: :sortable_attributes
  }

  def ensure(schema, opts) do
    opts = Task.validate_opts!(opts)
    client = Client.configured()
    uid = Index.uid(Index.new(schema), client.indexes)
    key = Index.primary_key(schema)

    with :ok <- ensure_key(client, uid, key, opts),
         {:ok, result} <- sync(client, schema, uid) do
      case result do
        :unchanged -> {:ok, :unchanged}
        task -> Task.await(client, task, opts)
      end
    end
  end

  defp ensure_key(client, uid, key, opts) do
    case Client.request(client, :get, "/indexes/#{uid}") do
      {:ok, %{"primaryKey" => ^key}} ->
        :ok

      {:ok, %{"primaryKey" => actual}} ->
        {:error,
         %Error{message: "Index #{uid} has primary key #{inspect(actual)}, expected #{key}"}}

      {:ok, _} ->
        {:error, %Error{message: "Invalid Meili index response"}}

      {:error, %Error{code: "index_not_found"}} ->
        with {:ok, task} <- Task.submit(client, :post, "/indexes", %{uid: uid, primaryKey: key}),
             {:ok, _} <- Task.await(client, task, opts),
             do: :ok

      error ->
        error
    end
  end

  def get(schema) do
    client = Client.configured()
    fetch(client, Index.uid(Index.new(schema), client.indexes))
  end

  defp fetch(client, uid) do
    case Client.request(client, :get, "/indexes/#{uid}/settings") do
      {:ok, settings} when is_map(settings) -> {:ok, settings}
      {:ok, _} -> {:error, %Error{message: "Invalid Meili settings response"}}
      error -> error
    end
  end

  def diff(schema) do
    with {:ok, settings} <- get(schema) do
      changes = changes(schema, settings)

      {:ok,
       Map.new(changes, fn {key, desired} ->
         {@keys[key], %{current: settings[to_string(key)], desired: desired}}
       end)}
    end
  end

  def sync(schema) do
    client = Client.configured()
    sync(client, schema, Index.uid(Index.new(schema), client.indexes))
  end

  defp sync(client, schema, uid) do
    with {:ok, settings} <- fetch(client, uid) do
      case changes(schema, settings) do
        patch when map_size(patch) == 0 -> {:ok, :unchanged}
        patch -> Task.submit(client, :patch, "/indexes/#{uid}/settings", patch)
      end
    end
  end

  defp changes(schema, settings) do
    Map.reject(Index.settings(schema), fn {key, desired} ->
      current = settings[to_string(key)]

      if key == :searchableAttributes or not is_list(current),
        do: current == desired,
        else: MapSet.new(current) == MapSet.new(desired)
    end)
  end
end
