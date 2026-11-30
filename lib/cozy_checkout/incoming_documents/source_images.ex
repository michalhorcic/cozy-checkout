defmodule CozyCheckout.IncomingDocuments.SourceImages do
  @moduledoc "Compatibility entry point for shared, pure receipt input preparation."
  defdelegate prepare(doc, config), to: CozyCheckout.ReceiptSourceImages
end
