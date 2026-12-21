defmodule Meili.IngestionTest do
  use ExUnit.Case, async: false
  alias Meili.{DefaultIndex, Error, Index, TestShop}

  setup :verify_requests

  defp verify_requests(context) do
    Application.put_env(:meili, :req_options, plug: {Req.Test, __MODULE__})
    Application.put_env(:meili, :indexes, %{TestShop => "preview"})

    on_exit(fn ->
      Application.delete_env(:meili, :req_options)
      Application.delete_env(:meili, :indexes)
    end)

    Req.Test.verify_on_exit!(context)
  end

  defp expect(method, path, response, opts \\ []) do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == method
      assert conn.request_path == path

      if Keyword.has_key?(opts, :body) do
        {:ok, raw, _} = Plug.Conn.read_body(conn)
        assert Jason.decode!(raw) == opts[:body]
      end

      if opts[:query], do: assert(conn.query_string == opts[:query])
      conn |> Plug.Conn.put_status(opts[:status] || 200) |> Req.Test.json(response)
    end)
  end

  defp queued(id), do: %{taskUid: id, status: "enqueued", type: "documentAdditionOrUpdate"}
  defp complete(id), do: expect("GET", "/tasks/#{id}", %{uid: id, status: "succeeded"})

  test "a replacement uses source names and returns before polling" do
    shop = %TestShop{id: "1", city: "Seoul", coordinates: %{lat: 37, lng: 127}}

    body = %{
      "objectID" => "1",
      "cityName" => "Seoul",
      "_geo" => %{"lat" => 37, "lng" => 127},
      "rating" => nil,
      "name" => nil,
      "tags" => nil
    }

    expect("POST", "/indexes/preview/documents", queued(1),
      body: [body],
      query: "primaryKey=objectID"
    )

    assert %Meili.Task{uid: 1, status: :enqueued} = task = Meili.index!(shop)
    expect("GET", "/tasks/1", %{uid: 1, status: "processing"})
    complete(1)
    assert %{status: :succeeded} = Meili.await!(task)
  end

  test "partial updates distinguish nil and omitted fields, deletes take IDs" do
    expect("PUT", "/indexes/preview/documents", queued(2),
      body: [%{"objectID" => "1", "cityName" => nil}]
    )

    Meili.update!(TestShop, %{id: "1", city: nil})
    expect("POST", "/indexes/preview/documents/delete-batch", queued(3), body: ["1", "2"])
    Meili.delete!(TestShop, ["1", "2"])
    expect("POST", "/indexes/default/documents/delete-batch", queued(4), body: [1])
    Meili.delete!(DefaultIndex, 1)
  end

  test "invalid documents fail before submission" do
    for doc <- [
          %{},
          %{id: "a b"},
          %{id: 1},
          %{id: "1", typo: true},
          %{id: "1", coordinates: %{lat: 91, lng: 0}},
          %{id: "1", rating: "bad"}
        ] do
      assert {:error, %Error{reason: :invalid_document}} =
               Meili.index(TestShop, [%{id: "ok"}, doc])
    end

    assert_raise Error, ~r/plain map/, fn -> Meili.update!(TestShop, %TestShop{id: "1"}) end
    assert {:error, %Error{}} = Meili.delete(DefaultIndex, "foo")
  end

  test "omitted settings restore server defaults and keep unrelated settings" do
    desired = %{filterableAttributes: [], sortableAttributes: [], searchableAttributes: ["*"]}
    assert Index.settings(DefaultIndex) == desired

    old = %{
      filterableAttributes: ["id"],
      sortableAttributes: ["id"],
      searchableAttributes: ["name"],
      synonyms: %{}
    }

    expect("GET", "/indexes/default/settings", old)

    assert %{filterable_attributes: %{current: ["id"], desired: []}} =
             Meili.diff_settings!(DefaultIndex)

    expect("GET", "/indexes/default/settings", old)

    expect("PATCH", "/indexes/default/settings", queued(4),
      body: %{
        "filterableAttributes" => [],
        "sortableAttributes" => [],
        "searchableAttributes" => ["*"]
      }
    )

    assert %{uid: 4} = Meili.sync_settings!(DefaultIndex)
    expect("GET", "/indexes/default/settings", desired)
    assert :unchanged = Meili.sync_settings!(DefaultIndex)
  end

  test "ensure waits for creation and patches only settings with meaningful changes" do
    expect("GET", "/indexes/preview", %{code: "index_not_found"}, status: 404)
    expect("POST", "/indexes", queued(1), body: %{"uid" => "preview", "primaryKey" => "objectID"})
    complete(1)
    settings = Index.settings(TestShop)

    expect("GET", "/indexes/preview/settings", %{
      settings
      | searchableAttributes: ["cityName", "name"],
        filterableAttributes: Enum.reverse(settings.filterableAttributes)
    })

    expect("PATCH", "/indexes/preview/settings", queued(2),
      body: %{"searchableAttributes" => ["name", "cityName"]}
    )

    complete(2)
    assert %{status: :succeeded} = Meili.ensure_index!(TestShop)
    expect("GET", "/indexes/preview", %{primaryKey: "objectID"})
    expect("GET", "/indexes/preview/settings", settings)
    assert :unchanged = Meili.ensure_index!(TestShop)
  end

  test "ensure refuses primary key mismatches" do
    expect("GET", "/indexes/preview", %{primaryKey: "id"})
    assert_raise Error, ~r/primary key/, fn -> Meili.ensure_index!(TestShop) end
  end

  test "bulk ingestion accepts maps, including nested sources and a final short batch" do
    for {ids, task} <- [{[1, 2], 1}, {[3], 2}] do
      body = Enum.map(ids, &%{"id" => &1, "address" => %{"city" => "Seoul"}})
      expect("POST", "/indexes/default/documents", queued(task), body: body)
      complete(task)
    end

    docs = Stream.map(1..3, &%{id: &1, city: "Seoul"})
    assert %{documents: 3, batches: 2} = Meili.index_all!(DefaultIndex, docs, batch_size: 2)
    assert %{documents: 0, batches: 0} = Meili.index_all!([])
  end

  test "failed tasks stop stream consumption and report confirmed progress" do
    expect("POST", "/indexes/preview/documents", queued(1))
    complete(1)
    expect("POST", "/indexes/preview/documents", queued(2))

    expect("GET", "/tasks/2", %{
      uid: 2,
      status: "failed",
      error: %{code: "bad_id", message: "invalid id"}
    })

    docs =
      Stream.map(1..3, fn id ->
        assert id < 3
        %TestShop{id: to_string(id)}
      end)

    assert {:error, %Error{documents: 1, batch: 2, task_uid: 2, code: "bad_id"}} =
             Meili.index_all(docs, batch_size: 1)
  end

  test "invalid timeouts fail before any work is submitted" do
    assert_raise ArgumentError, ~r/timeout/, fn ->
      Meili.index_all(TestShop, [%{id: "1"}], timeout: -1)
    end

    assert_raise ArgumentError, ~r/timeout/, fn -> Meili.ensure_index(TestShop, timeout: -1) end
  end

  test "timeout and cancellation preserve task identity" do
    assert {:error, %Error{reason: :timeout, task_uid: 1}} =
             Meili.await(%Meili.Task{uid: 1, status: :enqueued}, timeout: 0)

    expect("GET", "/tasks/1", %{uid: 1, status: "canceled"})
    assert_raise Error, ~r/canceled/, fn -> Meili.get_task!(1) |> Meili.await!() end
  end
end
