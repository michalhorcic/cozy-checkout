defmodule CozyCheckout.Correspondence.Encodings do
  @moduledoc false
  use Codepagex.Backend, encodings: [:iso_8859_1, :iso_8859_2, :windows_1250, :windows_1252]
end
