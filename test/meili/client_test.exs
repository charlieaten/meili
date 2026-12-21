defmodule Meili.ClientTest do
  use ExUnit.Case, async: false
  alias Meili.{TestShop, SearchResult, Error}
  require Meili.Query, as: Query

  setup do
    config = [
      url: "https://shops.example.test",
      api_key: "default-secret",
      req_options: [plug: {Req.Test, __MODULE__}],
      indexes: %{TestShop => "preview"}
    ]

    Application.put_all_env(meili: config)

    on_exit(fn ->
      for key <- Keyword.keys(config),
          do: Application.delete_env(:meili, key)
    end)

    %{typed: TestShop, raw: "shops"}
  end

  test "a typed query only resolves runtime configuration when executed" do
    query = TestShop |> Query.search("coffee") |> Query.filter(city == "Seoul")
    Application.put_env(:meili, :indexes, %{TestShop => "live"})

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.host == "shops.example.test"
      assert conn.request_path == "/indexes/live/search"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer default-secret"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert %{"filter" => [~s(cityName = "Seoul")]} = Jason.decode!(body)
      Req.Test.json(conn, %{hits: [%{objectID: "abc"}]})
    end)

    assert [%TestShop{id: "abc"}] = Meili.search!(query).hits
    refute inspect(query) =~ "default-secret"
    assert query.index.uid == "shops"
  end

  test "shortcuts accept a schema or a raw UID" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert %{"q" => "coffee"} = Jason.decode!(body)
      Req.Test.json(conn, %{hits: [%{objectID: conn.request_path}]})
    end)

    assert {:ok, %{hits: [%TestShop{id: "/indexes/preview/search"}]}} =
             Meili.search(TestShop, "coffee")

    assert [%{"objectID" => "/indexes/raw/search"}] = Meili.search!("raw", "coffee").hits
  end

  test "decodes selected fields and keeps native metadata", %{typed: index} do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/indexes/preview/search"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer default-secret"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      assert %{"q" => "abc", "attributesToRetrieve" => ["objectID", "cityName"]} =
               Jason.decode!(body)

      Req.Test.json(conn, %{
        hits: [%{objectID: "1", cityName: "Seoul", _rankingScore: 0.9}],
        estimatedTotalHits: 17,
        query: "abc",
        processingTimeMs: 3,
        facetDistribution: %{cityName: %{Seoul: 1}}
      })
    end)

    result = index |> Query.search("abc") |> Query.select([:id, :city]) |> Meili.search!()

    assert %SearchResult{
             hits: [%TestShop{id: "1", city: "Seoul", name: nil}],
             estimated_total_hits: 17,
             processing_time_ms: 3,
             query: "abc",
             facet_distribution: %{"cityName" => %{"Seoul" => 1}}
           } = result

    assert hd(result.raw["hits"])["_rankingScore"] == 0.9
  end

  test "multi-search preserves per-query decoding and order", %{raw: raw, typed: typed} do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/multi-search"
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      assert %{"queries" => [%{"indexUid" => "shops"}, %{"indexUid" => "preview"}]} =
               Jason.decode!(body)

      Req.Test.json(conn, %{
        results: [%{hits: [%{"unknown" => true}]}, %{hits: [%{objectID: "42"}]}]
      })
    end)

    assert [%{hits: [%{"unknown" => true}]}, %{hits: [%TestShop{id: "42"}]}] =
             Meili.multi_search!([Query.search(raw, "a"), Query.search(typed, "b")])
  end

  test "API errors retain the server code and bang functions raise", %{raw: index} do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{
        message: "Invalid filter",
        code: "invalid_search_filter",
        type: "invalid_request",
        link: "https://example.com"
      })
    end)

    assert {:error, %Error{status: 400, code: "invalid_search_filter", type: "invalid_request"}} =
             Meili.search(Query.new(index))

    assert_raise Error, "Invalid filter", fn -> Meili.search!(Query.new(index)) end
  end

  test "malformed successful responses and schema mismatches are errors", %{typed: index} do
    Req.Test.stub(__MODULE__, &Req.Test.json(&1, %{}))
    assert {:error, %Error{}} = Meili.search(Query.new(index))
    Req.Test.stub(__MODULE__, &Req.Test.json(&1, %{hits: [%{rating: "bad"}]}))
    assert {:error, %Error{message: message}} = Meili.search(Query.new(index))
    assert message =~ "rating"
  end
end
