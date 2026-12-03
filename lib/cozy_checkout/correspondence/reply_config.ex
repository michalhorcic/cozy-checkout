defmodule CozyCheckout.Correspondence.ReplyConfig do
  @moduledoc "Explicit SMTP opt-in. IMAP import and existing Resend deliveries are independent."

  def get do
    opts = Application.get_env(:cozy_checkout, :mailbox_smtp, [])

    if opts[:enabled] == true and
         Enum.all?(
           [:host, :username, :password, :account],
           &(is_binary(opts[&1]) and String.trim(opts[&1]) != "")
         ) and
         valid_address?(opts[:from]) and opts[:security] in ["ssl", "starttls"] and
         is_integer(opts[:port]) and opts[:port] in 1..65535 do
      {:ok, opts}
    else
      :disabled
    end
  end

  # Deliberately accepts bare ASCII mailbox addresses, never arbitrary header syntax.
  # Display names, SMTPUTF8 and quoted local-parts are outside the first sending version.
  def valid_address?(value) when is_binary(value) and byte_size(value) <= 254 do
    Regex.match?(
      ~r/\A[A-Za-z0-9.!#$%&'*+\/= ?^_`{|}~-]+@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\z/x,
      value
    ) and
      not String.contains?(value, ["..", " ", "\r", "\n", "\t"]) and
      not String.starts_with?(value, ".") and not String.contains?(value, ".@")
  end

  def valid_address?(_), do: false

  def adapter,
    do: Application.get_env(:cozy_checkout, :reply_transport, CozyCheckout.Correspondence.SMTP)
end
