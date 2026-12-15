defmodule CozyCheckout.SMTPDeliveryTest do
  use CozyCheckout.DataCase, async: false
  import CozyCheckout.BillingFixtures
  import Swoosh.Email, except: [from: 2]
  alias CozyCheckout.{Billing, GuestEmails, Mailer}
  alias CozyCheckout.Correspondence.{Outbox, Outgoing, MIME, AttachmentMIME}
  alias CozyCheckout.Workers.{BillingEmailWorker, BookingEmailWorker, ReplySendWorker}

  defmodule Transport do
    def deliver(outgoing, _) do
      send(Application.fetch_env!(:cozy_checkout, :smtp_delivery_owner), {:smtp, outgoing})

      case Application.get_env(:cozy_checkout, :smtp_delivery_result, :accepted) do
        :block -> receive do: (:release -> :accepted)
        :raise -> raise "simulated interrupted connection"
        result -> result
      end
    end
  end

  setup do
    keys = [
      Mailer,
      :mailbox_smtp,
      :mailbox_sync,
      :reply_transport,
      :smtp_delivery_owner,
      :smtp_delivery_result
    ]

    previous = Map.new(keys, &{&1, Application.fetch_env(:cozy_checkout, &1)})
    spool = Path.join(System.tmp_dir!(), "smtp-delivery-#{Ecto.UUID.generate()}")
    Application.put_env(:cozy_checkout, Mailer, adapter: CozyCheckout.Mail.SMTPAdapter)

    Application.put_env(:cozy_checkout, :mailbox_smtp,
      enabled: true,
      host: "smtp.example.com",
      port: 465,
      username: "house@example.com",
      password: "test-only",
      from: "house@example.com",
      security: "ssl",
      account: "primary"
    )

    Application.put_env(:cozy_checkout, :mailbox_sync,
      host: "imap.example.com",
      port: 993,
      username: "house@example.com",
      password: "test-only",
      account: "primary",
      sent: "Sent",
      inbox: "INBOX",
      attachments_storage: "local",
      attachments_spool_dir: spool
    )

    Application.put_env(:cozy_checkout, :reply_transport, Transport)
    Application.put_env(:cozy_checkout, :smtp_delivery_owner, self())
    Application.put_env(:cozy_checkout, :smtp_delivery_result, :accepted)

    on_exit(fn ->
      File.rm_rf!(spool)

      for {key, value} <- previous do
        case value do
          {:ok, value} -> Application.put_env(:cozy_checkout, key, value)
          :error -> Application.delete_env(:cozy_checkout, key)
        end
      end
    end)

    billing_fixture()
  end

  test "billing sends exact PDF through SMTP once and queues a separate Sent copy", %{
    booking: booking
  } do
    {delivery, job, pdf} = billing_job(booking)
    assert :ok = BillingEmailWorker.perform(job)
    assert_receive {:smtp, outgoing}
    assert outgoing.from_address == "house@example.com"
    assert outgoing.billing_delivery_id == delivery.id
    assert outgoing.booking_id == booking.id
    assert {:ok, decoded} = MIME.decode(outgoing.raw, "outgoing", DateTime.utc_now())
    assert decoded.subject == delivery.subject
    assert {:ok, [attachment]} = AttachmentMIME.manifest(outgoing.raw)
    assert attachment.content_type == "application/pdf"
    assert {:ok, ^pdf} = AttachmentMIME.extract(outgoing.raw, attachment.part)
    assert Repo.get!(Billing.Delivery, delivery.id).state == "accepted"
    stored = Repo.get!(Outgoing, outgoing.id)
    assert stored.raw == nil
    assert stored.imap_object_id

    assert Repo.get_by!(Oban.Job, worker: "CozyCheckout.Workers.ReplySentCopyWorker").args[
             "outbox_id"
           ] == stored.id

    assert :ok = BillingEmailWorker.perform(job)

    assert :ok =
             ReplySendWorker.perform(%Oban.Job{args: %{"outbox_id" => stored.id, "attempt" => 1}})

    refute_receive {:smtp, _}
  end

  test "unknown SMTP result blocks automatic retries and syncs manual resolution", %{
    booking: booking
  } do
    {delivery, job, _} = billing_job(booking)
    Application.put_env(:cozy_checkout, :smtp_delivery_result, :raise)
    assert {:discard, _} = BillingEmailWorker.perform(job)
    assert_receive {:smtp, outgoing}
    assert Repo.get!(Billing.Delivery, delivery.id).state == "unknown"
    assert {:discard, _} = BillingEmailWorker.perform(job)
    refute_receive {:smtp, _}
    assert {:error, :not_retryable} = Outbox.retry(outgoing.id, :all)
    assert {:ok, _} = Outbox.resolve(outgoing.id, :all, :not_sent)
    assert {:ok, retried} = Outbox.retry(outgoing.id, :all)
    Application.put_env(:cozy_checkout, :smtp_delivery_result, :accepted)

    assert :ok =
             ReplySendWorker.perform(%Oban.Job{
               args: %{"outbox_id" => retried.id, "attempt" => retried.attempt}
             })

    assert_receive {:smtp, %{raw: raw}}
    assert raw == outgoing.raw
    assert Repo.get!(Billing.Delivery, delivery.id).state == "accepted"
  end

  test "guest template and custom messages use SMTP and preserve their frozen content", %{
    booking: booking
  } do
    for content <- [
          %{type: :custom, body: "Vlastní zpráva"},
          %{type: :template, template_id: hd(GuestEmails.TemplateCatalog.list()).id}
        ] do
      assert {:ok, %{jobs: [job]}} =
               GuestEmails.enqueue_batch(content, "Pobyt", [
                 %{
                   booking_id: booking.id,
                   booking_name: "Host",
                   recipient_email: "guest@example.com"
                 }
               ])

      job = Repo.get!(Oban.Job, job.id)
      assert :ok = BookingEmailWorker.perform(job)
      assert_receive {:smtp, outgoing}
      assert outgoing.html_body == job.args["html_body"]
      assert outgoing.body == (job.args["text_body"] || "")
      assert outgoing.guest_delivery_id == job.args["delivery_id"]
      assert Repo.get!(GuestEmails.Delivery, job.args["delivery_id"]).state == "accepted"
      assert :ok = BookingEmailWorker.perform(job)
      assert :ok = BookingEmailWorker.perform(%{job | id: job.id + 100_000})
      refute_receive {:smtp, _}
    end
  end

  test "two concurrent application deliveries share a durable SMTP claim", %{booking: booking} do
    email =
      new()
      |> Swoosh.Email.from("house@example.com")
      |> to("guest@example.com")
      |> subject("Pobyt")
      |> text_body("Dobrý den")
      |> html_body("<p>Dobrý den</p>")
      |> put_private(:booking_id, booking.id)
      |> put_provider_option(:idempotency_key, Ecto.UUID.generate())

    Application.put_env(:cozy_checkout, :smtp_delivery_result, :block)
    task = Task.async(fn -> Mailer.deliver(email) end)
    assert_receive {:smtp, _}, 2000
    assert {:error, {:smtp_terminal, "sending"}} = Mailer.deliver(email)
    refute_receive {:smtp, _}
    send(task.pid, :release)
    assert {:ok, _} = Task.await(task)
  end

  test "SMTP encodes a populated Cc header and includes the copy recipient in the envelope", %{
    booking: booking
  } do
    email =
      new()
      |> Swoosh.Email.from("house@example.com")
      |> to("guest@example.com")
      |> cc("copy@example.com")
      |> subject("Pobyt")
      |> text_body("Dobrý den")
      |> put_private(:booking_id, booking.id)
      |> put_provider_option(:idempotency_key, Ecto.UUID.generate())

    assert {:ok, _} = Mailer.deliver(email)
    assert_receive {:smtp, outgoing}
    assert outgoing.cc_addresses == ["copy@example.com"]
    assert outgoing.raw =~ "\r\nCc: copy@example.com\r\n"
  end

  test "guest unknown results can be resolved without resending and keep history in sync", %{
    booking: booking
  } do
    assert {:ok, %{jobs: [job]}} =
             GuestEmails.enqueue_batch(%{type: :custom, body: "Dobrý den"}, "Pobyt", [
               %{
                 booking_id: booking.id,
                 booking_name: "Host",
                 recipient_email: "guest@example.com"
               }
             ])

    job = Repo.get!(Oban.Job, job.id)
    Application.put_env(:cozy_checkout, :smtp_delivery_result, {:unknown, "smtp_result_unknown"})
    assert {:discard, _} = BookingEmailWorker.perform(job)
    assert_receive {:smtp, outgoing}
    assert Repo.get!(GuestEmails.Delivery, outgoing.guest_delivery_id).state == "unknown"
    assert {:discard, _} = BookingEmailWorker.perform(job)
    refute_receive {:smtp, _}
    assert {:ok, _} = Outbox.resolve(outgoing.id, :all, :accepted)
    assert Repo.get!(GuestEmails.Delivery, outgoing.guest_delivery_id).state == "accepted"
    assert :ok = BookingEmailWorker.perform(job)
    refute_receive {:smtp, _}
  end

  test "interrupted SMTP claims are reconciled into the original billing history", %{
    booking: booking
  } do
    {delivery, job, _} = billing_job(booking)
    assert :ok = BillingEmailWorker.perform(job)
    assert_receive {:smtp, outgoing}

    Repo.update_all(from(o in Outgoing, where: o.id == ^outgoing.id),
      set: [state: "sending", started_at: DateTime.add(DateTime.utc_now(), -600, :second)]
    )

    Repo.update_all(from(d in Billing.Delivery, where: d.id == ^delivery.id),
      set: [state: "sending"]
    )

    assert {:ok, :done} = Outbox.reconcile()
    assert Repo.get!(Billing.Delivery, delivery.id).state == "unknown"
    refute_receive {:smtp, _}
  end

  test "SMTP configuration is required and never falls back to Resend", %{booking: booking} do
    {_delivery, job, _} = billing_job(booking)
    Application.put_env(:cozy_checkout, :mailbox_smtp, enabled: false)
    refute GuestEmails.configured?()
    assert {:error, _} = BillingEmailWorker.perform(job)
    refute_receive {:smtp, _}
    assert Repo.aggregate(Outgoing, :count) == 0
  end

  defp billing_job(booking) do
    document = issue!(booking, "final")
    pdf = "%PDF-immutable-test-bytes"
    document |> Ecto.Changeset.change(pdf: pdf) |> Repo.update!()
    attrs = Billing.Email.defaults(document) |> Map.put("consent", "true")
    {:ok, delivery} = Billing.enqueue_email(document.id, attrs, attrs["request_id"])
    {delivery, %Oban.Job{args: %{"delivery_id" => delivery.id}, attempt: 1, max_attempts: 5}, pdf}
  end
end
