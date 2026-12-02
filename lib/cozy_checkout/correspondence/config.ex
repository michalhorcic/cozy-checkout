defmodule CozyCheckout.Correspondence.Config do
  @moduledoc "Explicit opt-in and fixed initial history. Credentials never enter job arguments."
  def get do
    opts = Application.get_env(:cozy_checkout, :mailbox_sync, [])

    with true <- opts[:enabled] == true,
         true <-
           Enum.all?(
             [:host, :username, :password, :account, :inbox, :sent],
             &(is_binary(opts[&1]) and opts[&1] != "")
           ),
         true <- opts[:inbox] != opts[:sent],
         {:ok, since} <- Date.from_iso8601(opts[:since] || ""),
         true <- Date.compare(since, Date.utc_today()) != :gt,
         true <- is_integer(opts[:port]) and opts[:port] in 1..65535 do
      {:ok,
       opts
       |> Keyword.put(:since, since)
       |> Keyword.put(:batch_size, 20)
       |> Keyword.put(:max_bytes, 2_000_000)}
    else
      _ -> :disabled
    end
  end

  def adapter,
    do: Application.get_env(:cozy_checkout, :imap_adapter, CozyCheckout.Correspondence.IMAP)

  def folders(opts), do: [{opts[:inbox], "incoming"}, {opts[:sent], "outgoing"}]
end
