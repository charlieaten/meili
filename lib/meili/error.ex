defmodule Meili.Error do
  @moduledoc "Meili API, transport or response validation failure."
  defexception [:message, :status, :code, :type, :link, :reason, :task_uid, :batch, :documents]
end
