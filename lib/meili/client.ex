defmodule Meili.Client do
  @moduledoc false
  alias Meili.Error

  @derive {Inspect, except: [:request]}
  defstruct [:request, indexes: %{}]

  def configured do
    opts = Application.get_all_env(:meili)

    opts =
      Keyword.validate!(opts, [
        :api_key,
        indexes: %{},
        url: "http://127.0.0.1:7700",
        req_options: []
      ])

    request = Req.new(Keyword.merge([retry: false, redirect: false], opts[:req_options]))
    request = Req.merge(request, base_url: opts[:url])

    request =
      if opts[:api_key], do: Req.merge(request, auth: {:bearer, opts[:api_key]}), else: request

    %__MODULE__{request: request, indexes: opts[:indexes]}
  end

  def request(%__MODULE__{request: req}, method, path, body \\ nil) do
    opts = [method: method, url: path]
    opts = if is_nil(body), do: opts, else: Keyword.put(opts, :json, body)

    case Req.request(req, opts) do
      {:ok, %{status: status, body: data}} when status in 200..299 ->
        {:ok, data}

      {:ok, %{status: status, body: body}} ->
        error = if is_map(body), do: body, else: %{}

        {:error,
         %Error{
           status: status,
           code: error["code"],
           type: error["type"],
           link: error["link"],
           message: error["message"] || "Meili HTTP #{status}"
         }}

      {:error, reason} ->
        {:error,
         %Error{
           message: "Meili request failed: #{Exception.message(reason)}",
           reason: reason
         }}
    end
  end
end
