defmodule CozyCheckout.Mail.SMTPAdapter do
  @moduledoc "Routes application emails through the durable correspondence outbox and Sent filing."
  use Swoosh.Adapter
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    ManagedObjects,
    IMAPObject,
    MIME,
    Outgoing,
    ReplyConfig,
    ReplyContent,
    SentCopies
  }

  @impl true
  def deliver(email, _config) do
    # SMTP claims must commit independently of the caller before any network send.
    if Repo.in_transaction?() do
      {:error, :smtp_requires_independent_transaction}
    else
      with {:ok, config} <- smtp_config(),
           {:ok, id} <- identity(email),
           {:ok, outgoing} <- prepare(email, id, config),
           :ok <-
             CozyCheckout.Workers.ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => outgoing.id, "attempt" => outgoing.attempt}
             }) do
        case Repo.get!(Outgoing, outgoing.id) do
          %{state: "accepted"} -> {:ok, %{id: outgoing.id}}
          %{state: state} -> {:error, {:smtp_terminal, state}}
        end
      end
    end
  end

  defp smtp_config do
    case ReplyConfig.get() do
      {:ok, _} = config -> config
      :disabled -> {:error, :smtp_not_configured}
    end
  end

  defp identity(email) do
    case email.provider_options[:idempotency_key] do
      key when is_binary(key) and key != "" ->
        <<uuid::binary-size(16), _::binary>> = :crypto.hash(:sha256, "smtp:" <> key)
        Ecto.UUID.load(uuid)

      _ ->
        {:error, :smtp_identity_required}
    end
  end

  defp prepare(email, id, config) do
    case Repo.get(Outgoing, id) do
      nil -> create(email, id, config)
      outgoing -> {:ok, outgoing}
    end
  end

  defp create(email, id, config) do
    now = email.private[:sent_at] || DateTime.utc_now()
    now = DateTime.from_unix!(DateTime.to_unix(now, :microsecond), :microsecond)
    to = Enum.map(email.to, &elem(&1, 1))
    cc = Enum.map(email.cc, &elem(&1, 1))
    header = "<#{id}@#{List.last(String.split(config[:from], "@"))}>"

    headers = [
      {"From", config[:from]},
      {"Reply-To", config[:from]},
      {"To", Enum.join(to, ", ")},
      {"Subject", email.subject},
      {"Message-ID", header},
      {"Date", Calendar.strftime(now, "%a, %d %b %Y %H:%M:%S +0000")},
      {"MIME-Version", "1.0"}
    ]

    headers = if cc == [], do: headers, else: headers ++ [{"Cc", Enum.join(cc, ", ")}]

    files =
      Enum.map(email.attachments, fn attachment ->
        %{
          filename: attachment.filename,
          bytes: attachment.data,
          content_type: attachment.content_type
        }
      end)

    with true <-
           email.bcc == [] and to != [] and length(to ++ cc) <= 50 and
             is_binary(email.subject) and not String.contains?(email.subject, ["\r", "\n", <<0>>]) and
             Enum.all?(to ++ cc, &ReplyConfig.valid_address?/1),
         {:ok, raw} <-
           ReplyContent.encode(headers, email.text_body || "", email.html_body || "", files, id),
         {:ok, decoded} <- MIME.decode(raw, "outgoing", now),
         {:ok, object} <- store(raw, files) do
      Repo.transact(fn ->
        # Serialize creation with the same stable identity, including after a worker restart.
        if object,
          do: Repo.one!(from o in IMAPObject, where: o.id == ^object.id, lock: "FOR UPDATE")

        outgoing =
          struct!(
            Outgoing,
            Map.merge(SentCopies.attributes(), %{
              id: id,
              booking_id: email.private[:booking_id],
              billing_delivery_id: email.private[:billing_delivery_id],
              guest_delivery_id: email.private[:guest_delivery_id],
              account: config[:account],
              from_address: config[:from],
              to_addresses: to,
              cc_addresses: cc,
              subject: email.subject,
              body: email.text_body || "",
              html_body: email.html_body,
              raw: if(object, do: nil, else: raw),
              imap_object_id: object && object.id,
              has_attachments: files != [],
              decoded_metadata: ReplyContent.metadata(decoded),
              message_id_header: header,
              content_fingerprint: decoded.content_fingerprint,
              inserted_at: now,
              updated_at: now
            })
          )

        Repo.insert!(Outgoing.persistence_changeset(outgoing),
          on_conflict: :nothing,
          conflict_target: [:id],
          log: false
        )

        if object, do: ManagedObjects.retain!(object)
        {:ok, Repo.get!(Outgoing, id)}
      end)
    else
      false -> {:error, :invalid_recipients}
      error -> error
    end
  end

  defp store(_raw, []), do: {:ok, nil}
  defp store(raw, _files), do: ManagedObjects.store(raw, "outgoing")
end
