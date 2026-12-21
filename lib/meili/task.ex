defmodule Meili.Task do
  @moduledoc """
  A server-side write. Submission acknowledges queueing only.
  Awaiting a task reports failures and cancellations. A timeout stops polling
  without canceling the remote task.
  """
  alias Meili.{Client, Error}

  defstruct [:uid, :status, :type, :index_uid, :error]

  @statuses %{
    "enqueued" => :enqueued,
    "processing" => :processing,
    "succeeded" => :succeeded,
    "failed" => :failed,
    "canceled" => :canceled
  }

  @doc false
  def submit(client, method, path, body) do
    with {:ok, response} <- Client.request(client, method, path, body) do
      decode(response, "taskUid")
    end
  end

  @doc false
  def get(client, uid) when is_integer(uid) and uid >= 0 do
    with {:ok, response} <- Client.request(client, :get, "/tasks/#{uid}") do
      decode(response, "uid")
    end
  end

  defp decode(body, key) do
    with %{^key => uid, "status" => status} when is_integer(uid) and uid >= 0 <- body,
         {:ok, state} <- Map.fetch(@statuses, status) do
      {:ok,
       %__MODULE__{
         uid: uid,
         status: state,
         type: body["type"],
         index_uid: body["indexUid"],
         error: body["error"]
       }}
    else
      _ -> {:error, %Error{message: "Invalid Meili task response"}}
    end
  end

  @doc false
  def validate_opts!(opts) do
    timeout = Keyword.validate!(opts, timeout: 30_000)[:timeout]

    unless is_integer(timeout) and timeout >= 0,
      do: raise(ArgumentError, "timeout must be non-negative milliseconds")

    [timeout: timeout]
  end

  @doc false
  def await(client, %__MODULE__{} = task, opts) do
    timeout = validate_opts!(opts)[:timeout]
    poll(client, task, System.monotonic_time(:millisecond) + timeout, 0)
  end

  defp poll(_, %{status: :succeeded} = task, _, _), do: {:ok, task}

  defp poll(_, %{status: status, uid: uid, error: error}, _, _)
       when status in [:failed, :canceled] do
    detail = if is_map(error), do: error, else: %{}

    {:error,
     %Error{
       task_uid: uid,
       message: "Meili task #{uid} #{status} #{detail["message"]}" |> String.trim(),
       code: detail["code"],
       type: detail["type"],
       link: detail["link"],
       reason: status
     }}
  end

  defp poll(client, task, deadline, delay) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining <= 0 do
      {:error,
       %Error{task_uid: task.uid, reason: :timeout, message: "Meili task #{task.uid} timed out"}}
    else
      Process.sleep(min(delay, remaining))

      if System.monotonic_time(:millisecond) >= deadline do
        poll(client, task, deadline, 0)
      else
        case get(client, task.uid) do
          {:ok, next} -> poll(client, next, deadline, min(500, max(50, delay * 2)))
          {:error, error} -> {:error, %{error | task_uid: task.uid}}
        end
      end
    end
  end
end
