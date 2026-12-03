defmodule CozyCheckout.Correspondence.SMTP do
  @moduledoc "One TLS-verified SMTP transaction. No library retries and no raw server errors in logs."

  def deliver(outgoing, opts) do
    client = Application.get_env(:cozy_checkout, :smtp_client, :gen_smtp_client)

    result =
      client.send_blocking(
        {outgoing.from_address, outgoing.to_addresses ++ outgoing.cc_addresses, outgoing.raw},
        options(opts)
      )

    classify(result)
  rescue
    _ -> {:unknown, "transport_exception"}
  catch
    _, _ -> {:unknown, "transport_interrupted"}
  end

  def options(opts) do
    tls = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: String.to_charlist(opts[:host]),
      depth: 99,
      versions: [:"tlsv1.2", :"tlsv1.3"],
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    base = [
      relay: opts[:host],
      port: opts[:port],
      username: opts[:username],
      password: opts[:password],
      auth: :always,
      retries: 0,
      no_mx_lookups: true,
      timeout: 20_000,
      trace_fun: fn _, _ -> :ok end
    ]

    if opts[:security] == "ssl",
      do:
        base ++
          [
            ssl: true,
            tls: :never,
            sockopts: [:binary, packet: :line, active: false, keepalive: true] ++ tls
          ],
      else: base ++ [ssl: false, tls: :always, tls_options: tls]
  end

  defp classify(receipt) when is_binary(receipt), do: :accepted

  defp classify({:error, _, {:permanent_failure, _, :auth_failed}}),
    do: {:failed, "authentication"}

  defp classify({:error, _, {:missing_requirement, _, _}}),
    do: {:failed, "secure_connection_required"}

  defp classify({:error, _, {kind, _, <<code, _, _::binary>>}})
       when kind in [:permanent_failure, :temporary_failure] and code in [?4, ?5],
       do: {:failed, "smtp_rejected"}

  defp classify(_), do: {:unknown, "smtp_result_unknown"}
end
