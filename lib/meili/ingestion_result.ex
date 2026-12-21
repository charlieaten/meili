defmodule Meili.IngestionResult do
  @moduledoc "Confirmed writes from a completed ingestion, including server wait time."
  defstruct documents: 0, batches: 0, duration_ms: 0
end
