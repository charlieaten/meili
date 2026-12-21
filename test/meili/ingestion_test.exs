defmodule Meili.IngestionTest do
  use ExUnit.Case, async: false
  alias Meili.{DefaultIndex, Error, TestShop}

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

  test "timeout and cancellation preserve task identity" do
    assert {:error, %Error{reason: :timeout, task_uid: 1}} =
             Meili.await(%Meili.Task{uid: 1, status: :enqueued}, timeout: 0)

    expect("GET", "/tasks/1", %{uid: 1, status: "canceled"})
    assert_raise Error, ~r/canceled/, fn -> Meili.get_task!(1) |> Meili.await!() end
  end
end
