defmodule CozyCheckoutWeb.BillingLive.Documents do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.Billing
  alias CozyCheckout.Abra.{Accommodation, PaymentStatus, PdfAttachments, Transfers}
  alias CozyCheckout.Billing.Presentation
  alias CozyCheckoutWeb.BillingLive.Helpers

  def mount(_, _, socket) do
    if connected?(socket), do: Process.send_after(self(), :abra_tick, 10_000)
    {:ok, assign(socket, page_title: "Doklady z rezervací", abra_transfers: %{})}
  end

  def handle_info(:abra_tick, socket) do
    Process.send_after(self(), :abra_tick, 10_000)

    if socket.assigns.document do
      {:noreply, refresh_abra(socket)}
    else
      {:noreply,
       assign(socket,
         abra_transfers: Transfers.for_documents(socket.assigns.documents),
         abra_payments: PaymentStatus.for_documents(socket.assigns.documents)
       )}
    end
  end

  def handle_info({:manual_delivery_changed, _id}, socket),
    do: {:noreply, put_flash(socket, :info, "Evidence ručního odeslání byla uložena")}

  def handle_params(%{"id" => id}, _, socket) do
    doc = Billing.get_document!(id)

    {:noreply,
     assign(socket,
       document: doc,
       advance_preview: nil,
       advance_attrs: %{},
       advance_form: to_form(advance_defaults(doc), as: :advance),
       abra_export: Accommodation.get_export(id),
       abra_payment: PaymentStatus.for_documents([doc])[id],
       abra_pdf: PdfAttachments.status(id),
       abra_pdf_enabled?: PdfAttachments.enabled?(),
       abra_enabled?:
         Accommodation.enabled?() and
           (doc.kind == "advance" or
              (doc.kind == "final" and CozyCheckout.Abra.FinalInvoiceExport.enabled?())),
       correction_form:
         to_form(
           %{"request_id" => Ecto.UUID.generate(), "tax_date" => to_string(Billing.today())},
           as: :correction
         ),
       email_form: to_form(Helpers.email_defaults(doc), as: :email)
     )}
  end

  def handle_params(params, _, socket) do
    documents = Billing.list_documents(params)

    {:noreply,
     assign(socket,
       document: nil,
       documents: documents,
       abra_transfers: Transfers.for_documents(documents),
       abra_payments: PaymentStatus.for_documents(documents),
       filter_form: to_form(Map.take(params, ["kind", "number"]), as: :filter)
     )}
  end

  def handle_event("delete-document", _, socket) do
    case Billing.delete_document(socket.assigns.document.id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Faktura byla smazána")
         |> push_navigate(to: ~p"/admin/billing")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, reason)}
    end
  end

  def handle_event("advance-change", _, socket),
    do: {:noreply, assign(socket, :advance_preview, nil)}

  def handle_event("advance-preview", %{"advance" => attrs}, socket) do
    case Billing.preview_advance_update(socket.assigns.document.id, attrs) do
      {:ok, preview} ->
        {:noreply,
         assign(socket,
           advance_preview: preview,
           advance_attrs: attrs,
           advance_form: to_form(attrs, as: :advance)
         )}

      {:error, error} ->
        {:noreply,
         socket |> assign(:advance_preview, nil) |> put_flash(:error, Helpers.error(error))}
    end
  end

  def handle_event("advance-update", _, %{assigns: %{advance_preview: nil}} = socket),
    do: {:noreply, put_flash(socket, :error, "Nejprve zobrazte náhled aktualizace")}

  def handle_event("advance-update", _, socket) do
    attrs =
      Map.put(socket.assigns.advance_attrs, "preview_token", socket.assigns.advance_preview.token)

    case Billing.update_advance(socket.assigns.document.id, attrs) do
      {:ok, doc} ->
        {:noreply,
         socket
         |> assign(document: doc, advance_preview: nil)
         |> refresh_abra()
         |> put_flash(
           :info,
           "Zálohovka aktualizována. Změnu do ABRA odešlete tlačítkem Aktualizovat v ABRA."
         )}

      {:error, error} ->
        {:noreply,
         socket |> assign(:advance_preview, nil) |> put_flash(:error, Helpers.error(error))}
    end
  end

  def handle_event("filter", %{"filter" => attrs}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/admin/billing?#{attrs}")}

  def handle_event("abra-payment-refresh", _, socket) do
    case PaymentStatus.enqueue(socket.assigns.document.booking_id) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, "Ověření úhrad zařazeno")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, Helpers.error(reason))}
    end
  end

  def handle_event("abra-export", _, socket) do
    case Accommodation.enqueue(socket.assigns.document.id) do
      {:ok, export} ->
        {:noreply,
         socket |> assign(:abra_export, export) |> put_flash(:info, "Export do ABRA zařazen")}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, Helpers.error(error))}
    end
  end

  def handle_event("abra-refresh", _, socket) do
    {:noreply, refresh_abra(socket)}
  end

  def handle_event("abra-pdf-send", _, socket) do
    case PdfAttachments.enqueue(socket.assigns.document.id) do
      {:ok, _transfer} ->
        {:noreply,
         socket |> refresh_abra() |> put_flash(:info, "PDF zařazeno k odeslání do ABRA")}

      {:error, reason} ->
        {:noreply, socket |> refresh_abra() |> put_flash(:error, Helpers.error(reason))}
    end
  end

  def handle_event("email", %{"email" => attrs}, socket) do
    case Billing.enqueue_email(socket.assigns.document.id, attrs, attrs["request_id"]) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(
           :email_form,
           to_form(Map.put(attrs, "request_id", Ecto.UUID.generate()), as: :email)
         )
         |> put_flash(:info, "E-mail zařazen k odeslání")}

      {:error, error} ->
        {:noreply,
         socket
         |> assign(:email_form, to_form(attrs, as: :email))
         |> put_flash(:error, Helpers.error(error))}
    end
  end

  def handle_event("correct", %{"correction" => attrs}, socket) do
    case Billing.correct(socket.assigns.document.id, attrs, attrs["request_id"]) do
      {:ok, doc} ->
        {:noreply, push_navigate(socket, to: ~p"/admin/billing/documents/#{doc.id}")}

      {:error, error} ->
        {:noreply,
         socket
         |> assign(:correction_form, to_form(attrs, as: :correction))
         |> put_flash(:error, Helpers.error(error))}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      content_class="mx-auto w-full max-w-7xl space-y-6"
      main_class="px-4 py-6 sm:px-6 lg:px-8 lg:py-8"
    >
      <div class="max-w-6xl mx-auto space-y-6">
        <h1 class="text-3xl font-bold">Doklady z rezervací</h1>
        <div :if={!@document} class="space-y-4">
          <.form
            for={@filter_form}
            id="billing-filter"
            phx-submit="filter"
            class="flex gap-3 items-end"
          >
            <.input
              field={@filter_form[:kind]}
              type="select"
              label="Druh"
              options={[{"Všechny", ""}] ++ Billing.kinds()}
            /><.input field={@filter_form[:number]} label="Číslo obsahuje" /><button class="btn">Filtrovat</button>
          </.form>
          <div class="overflow-x-auto bg-white rounded-xl">
            <table class="table">
              <thead>
                <tr>
                  <th>Číslo</th><th>Druh</th><th>Odběratel</th><th>Vystaveno</th><th>Splatnost</th><th>
                    Celkem
                  </th><th>ABRA</th>
                </tr>
              </thead><tbody>
                <tr :for={doc <- @documents}>
                  <td>
                    <div class="flex items-center gap-1">
                      <.link class="link" navigate={~p"/admin/billing/documents/#{doc.id}"}>{doc.number}</.link>
                      <CozyCheckoutWeb.BillingComponents.document_info
                        document={doc}
                        statuses={Map.get(@abra_transfers, doc.id, [])}
                        payment_status={Map.get(@abra_payments, doc.id)}
                      />
                    </div>
                  </td><td>{Billing.kind_label(doc.kind)}</td><td>
                    {doc.snapshot["customer"]["name"]}
                  </td><td>{Presentation.date(doc.issued_on)}</td><td>
                    {if doc.kind == "tax_receipt", do: "—", else: Presentation.date(doc.due_on)}
                  </td><td>
                    {Presentation.amount(doc.total)}
                  </td><td>
                    <CozyCheckoutWeb.BillingComponents.abra_payment_status
                      :if={Map.has_key?(@abra_payments, doc.id)}
                      show_info={false}
                      status={@abra_payments[doc.id]}
                    />
                    <CozyCheckoutWeb.BillingComponents.abra_status
                      show_info={false}
                      document={doc}
                      statuses={Map.get(@abra_transfers, doc.id, [])}
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
        <div :if={@document} class="space-y-6">
          <button
            :if={@document.kind in ["advance", "final"]}
            id="delete-document"
            class="btn btn-error btn-outline"
            phx-click="delete-document"
            data-confirm="Smazat celou fakturu? Pokud byla přenesena do ABRA, bude také stornována. Doklad zůstane uložen v historii."
          >Smazat fakturu</button>
          <section class="bg-white p-6 rounded-xl space-y-4">
            <h2 class="text-2xl font-bold">
              {Billing.kind_label(@document.kind)} {@document.number}
            </h2>
            <p>
              Odběratel: {@document.snapshot["customer"]["name"]} · Vystaveno {Presentation.date(
                @document.issued_on
              )}
              <span :if={@document.kind != "advance"}>
                · {if @document.kind == "tax_receipt", do: "Přijetí platby", else: "DUZP"} {Presentation.date(
                  @document.tax_date
                )}
              </span>
              · VS {@document.variable_symbol}
            </p>
            <p
              :if={
                @document.kind == "tax_receipt" &&
                  Date.diff(@document.issued_on, @document.tax_date) > 15
              }
              class="alert alert-warning"
            >
              Doklad byl vystaven více než 15 dnů po přijetí platby.
            </p>
            <p :if={@document.snapshot["reason"]}>
              Oprava {@document.snapshot["original_number"]}: {@document.snapshot["reason"]}
            </p>
            <CozyCheckoutWeb.BillingComponents.advance_breakdown
              id="advance-document-breakdown"
              document={@document}
            />
            <p
              :for={line <- Presentation.lines(@document)}
              :if={is_nil(Presentation.advance_breakdown(@document))}
            >
              {Presentation.line_label(line, @document.kind)}: {Presentation.amount(line["gross"])}
            </p>
            <p :for={line <- @document.snapshot["deductions"] || []}>
              {line["name"]}: {Presentation.amount(line["gross"])}
            </p>
            <p class="text-xl font-bold">
              {if @document.kind == "advance", do: "Požadovaná záloha:", else: "Celkem"} {Presentation.amount(
                @document.total
              )}
            </p>
            <div class="flex gap-3">
              <.link
                href={~p"/admin/billing/documents/#{@document.id}/pdf"}
                class="btn btn-primary"
                target="_blank"
              >Stáhnout uložené PDF</.link><.link
                navigate={
                  ~p"/admin/bookings/#{@document.booking_id}/billing?#{%{payer: @document.billing_account_id}}"
                }
                class="btn"
              >Doklady a platby pobytu</.link>
            </div>
          </section>
          <section
            :if={@document.kind == "advance"}
            id="advance-update"
            class="bg-white p-6 rounded-xl space-y-4"
          >
            <h2 class="text-xl font-bold">Aktualizovat zálohovku podle kalkulace</h2>
            <p>
              Nejprve upravte kalkulaci pobytu. Tady převezmete její položky do stejné zálohovky a PDF se stejným číslem a VS. Aktualizace je dostupná před přijetím platby.
            </p>
            <.form
              for={@advance_form}
              id="advance-update-form"
              phx-submit="advance-preview"
              phx-change="advance-change"
              class="flex flex-wrap gap-3 items-end"
            >
              <.input
                field={@advance_form[:percent]}
                type="number"
                label="Záloha v %"
                step="0.01"
                min="0.01"
                max="100"
              />
              <.input
                field={@advance_form[:amount]}
                type="number"
                label="Nebo částka zálohy (má přednost)"
                step="0.01"
                min="0.01"
              />
              <button class="btn" phx-disable-with="Připravuji…">Náhled aktualizace</button>
            </.form>
            <div :if={@advance_preview} id="advance-update-preview" class="space-y-3">
              <CozyCheckoutWeb.BillingComponents.advance_breakdown
                id="advance-update-breakdown"
                document={@advance_preview}
              />
              <p>
                Požadovaná záloha: {Presentation.amount(@document.total)} →
                <strong>{Presentation.amount(@advance_preview.total)}</strong>
              </p>
              <button
                id="advance-update-confirm"
                phx-click="advance-update"
                phx-disable-with="Aktualizuji…"
                class="btn btn-primary"
              >Aktualizovat v Cozy</button>
            </div>
          </section>
          <section
            :if={@document.kind in ["advance", "final"] && (@abra_enabled? || @abra_export)}
            id="accommodation-abra"
            class="bg-white p-6 rounded-xl space-y-4"
          >
            <h2 class="text-xl font-bold">ABRA · ubytování</h2>
            <CozyCheckoutWeb.BillingComponents.abra_payment_status
              :if={@abra_payment}
              status={@abra_payment}
            />
            <button
              :if={@abra_payment && @abra_enabled?}
              id="abra-payment-refresh"
              phx-click="abra-payment-refresh"
              class="btn"
              phx-disable-with="Zařazuji…"
            >
              Ověřit úhrady v ABRA
            </button>
            <p :if={!@abra_export}>Doklad zatím nebyl exportován.</p>
            <div :if={@abra_export}>
              <p>Stav: {abra_state(@abra_export.state)} · pokusů: {@abra_export.attempts}</p>
              <p>Cílová firma: {@abra_export.company_id}</p>
              <p :if={@abra_export.remote_id}>ID dokladu: {@abra_export.remote_id}</p>
              <p :if={@abra_export.error} class="text-red-700">{@abra_export.error}</p>
            </div>
            <button
              :if={
                @abra_enabled? &&
                  (!@abra_export ||
                     @abra_export.state in ["failed", "retrying", "waiting", "outdated"])
              }
              id="accommodation-abra-export"
              phx-click="abra-export"
              phx-disable-with="Zařazuji…"
              class="btn btn-primary"
            >{cond do
              @abra_export &&
                  (@abra_export.state == "outdated" || @abra_export.verification["advance_update"]) ->
                "Aktualizovat v ABRA"

              @abra_export ->
                "Opakovat export do ABRA"

              true ->
                "Exportovat do ABRA"
            end}</button>
            <button phx-click="abra-refresh" class="btn">Obnovit stav exportu</button>
          </section>
          <section
            :if={@document.kind in ["advance", "final"]}
            id="accommodation-abra-pdf"
            class="bg-white p-6 rounded-xl space-y-4"
          >
            <h2 class="text-xl font-bold">PDF v ABRA</h2>
            <p id="accommodation-abra-pdf-state">
              {pdf_state(@abra_pdf)}
            </p>
            <p :if={!@abra_pdf_enabled?} id="accommodation-abra-pdf-disabled" class="text-primary-500">
              Odesílání PDF do ABRA je vypnuté. Pro odeslání je potřeba funkci zapnout v konfiguraci aplikace.
            </p>
            <p
              :if={!@abra_export || @abra_export.state != "synced"}
              id="accommodation-abra-pdf-waiting"
            >
              PDF lze odeslat po úspěšném exportu této faktury do ABRA.
            </p>
            <p :if={
              @abra_pdf_enabled? && @abra_export && @abra_export.state == "synced" && !@abra_pdf
            }>
              Automatické zařazení probíhá jednou za minutu. PDF můžete odeslat i tlačítkem níže.
            </p>
            <p
              :if={@abra_pdf && @abra_pdf.error}
              id="accommodation-abra-pdf-error"
              class="text-red-700"
            >
              {@abra_pdf.error}
            </p>
            <button
              :if={
                @abra_pdf_enabled? && @abra_export && @abra_export.state == "synced" &&
                  (!@abra_pdf || @abra_pdf.state == "failed")
              }
              id="accommodation-abra-pdf-send"
              phx-click="abra-pdf-send"
              phx-disable-with="Zařazuji PDF…"
              class="btn btn-primary"
            >{if @abra_pdf, do: "Znovu odeslat PDF do ABRA", else: "Odeslat PDF do ABRA"}</button>
            <button id="accommodation-abra-pdf-refresh" phx-click="abra-refresh" class="btn">
              Obnovit stav PDF
            </button>
          </section>
          <section class="bg-white p-6 rounded-xl space-y-4">
            <h2 class="text-xl font-bold">Odeslání dokladu</h2>
            <CozyCheckoutWeb.BillingComponents.email_form id="billing-email" form={@email_form} />
            <.live_component
              module={CozyCheckoutWeb.BillingLive.ManualDeliveryComponent}
              id={"document-manual-#{@document.id}"}
              document_id={@document.id}
            />
          </section>
          <section
            :if={@document.kind in ["final", "tax_receipt"]}
            class="bg-white p-6 rounded-xl space-y-4"
          >
            <h2 class="text-xl font-bold">Opravný daňový doklad</h2>
            <p>
              Původní doklad zůstane zachovaný. Vratku peněz evidujte následně u pobytu. Lze snížit i zvýšit cenu; vždy uveďte důvod.
            </p>
            <.form
              for={@correction_form}
              id="billing-correction"
              phx-submit="correct"
              class="grid md:grid-cols-3 gap-3"
            >
              <input
                type="hidden"
                name="correction[request_id]"
                value={@correction_form[:request_id].value}
              />
              <.input
                field={@correction_form[:direction]}
                type="select"
                label="Změna ceny"
                options={[{"Snížení", "decrease"}, {"Zvýšení", "increase"}]}
              />
              <.input
                field={@correction_form[:amount]}
                type="number"
                step="0.01"
                min="0.01"
                label="Rozdíl celkové ceny"
                required
              /><.input field={@correction_form[:tax_date]} type="date" label="Datum opravy" required /><.input
                field={@correction_form[:reason]}
                label="Důvod opravy"
                required
              /><button class="btn btn-primary md:col-span-3" phx-disable-with="Vystavuji…">Vystavit opravu</button>
            </.form>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp refresh_abra(socket) do
    id = socket.assigns.document.id

    assign(socket,
      abra_export: Accommodation.get_export(id),
      abra_payment: PaymentStatus.for_documents([socket.assigns.document])[id],
      abra_pdf: PdfAttachments.status(id),
      abra_pdf_enabled?: PdfAttachments.enabled?()
    )
  end

  defp advance_defaults(doc) do
    calculation = doc.snapshot["advance_calculation"] || %{}

    if calculation["method"] == "percent",
      do: %{"percent" => calculation["percent"], "amount" => ""},
      else: %{"percent" => "", "amount" => to_string(doc.total)}
  end

  defp abra_state("outdated"), do: "Zálohovka změněna v Cozy; čeká na aktualizaci v ABRA"
  defp abra_state("waiting"), do: "Čeká na podmínky"
  defp abra_state("queued"), do: "Čeká na export"
  defp abra_state("retrying"), do: "Čeká na opakování"
  defp abra_state("failed"), do: "Chyba exportu"
  defp abra_state("synced"), do: "Exportováno"

  defp pdf_state(nil), do: "PDF zatím nebylo zařazeno k odeslání."
  defp pdf_state(%{state: "queued"}), do: "PDF čeká na odeslání."
  defp pdf_state(%{state: "failed"}), do: "Přenos PDF se nezdařil."
  defp pdf_state(%{state: "uploaded"}), do: "PDF přeneseno a ověřeno v ABRA."
end
