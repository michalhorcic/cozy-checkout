defmodule CozyCheckoutWeb.BillingComponents do
  @moduledoc "Shared billing document presentation and delivery forms."
  use CozyCheckoutWeb, :html

  alias CozyCheckout.Billing.Presentation

  attr :id, :string, required: true
  attr :label, :string, required: true
  slot :inner_block, required: true

  def billing_info(assigns) do
    ~H"""
    <details id={@id} phx-hook="BillingInfo" class="billing-info">
      <summary
        aria-label={@label}
        class="inline-flex cursor-pointer list-none items-center rounded p-1 text-primary-400 hover:text-primary-700 focus-visible:outline-2"
      >
        <.icon name="hero-information-circle" class="size-4" />
      </summary>
      <div class="billing-info-content" role="note">{render_slot(@inner_block)}</div>
    </details>
    """
  end

  attr :id, :string, required: true
  attr :preview, :map, required: true
  attr :target, :any, default: nil
  attr :confirm_id, :string, default: "bank-confirm-payment"

  def bank_payment_confirmation(assigns) do
    ~H"""
    <div class="space-y-4">
      <h2 id={@id <> "-title"} class="pr-10 text-xl font-bold">
        {if @preview.document.kind == "final",
          do: "Potvrdit bankovní doplatek",
          else: "Potvrdit přijetí zálohy"}
      </h2>
      <p id={@id <> "-description"}>
        Doklad {@preview.document.number} · VS {@preview.movement.variable_symbol}
      </p>
      <p>
        {Presentation.amount(@preview.movement.amount)} · {Presentation.date(
          @preview.movement.paid_on
        )} · {@preview.movement.counterparty}
      </p>
      <p :if={@preview.document.kind == "final"}>
        Potvrzením se zaeviduje doplatek a existující bankovní pohyb se spáruje s konečnou fakturou v ABRA. Nevznikne ZDD ani nový bankovní pohyb.
      </p>
      <p :if={@preview.document.kind == "advance"}>
        Potvrzením vznikne skutečná platba a uzamčený daňový doklad k přijaté záloze. Zaeviduje se celá přijatá částka včetně případného přeplatku výzvy. Účetní vazby se následně přenesou do ABRA. Potvrzení nelze jednoduše vrátit zpět.
      </p>
      <p :if={@preview.document.kind == "advance" && Map.get(@preview, :source_payment_amount)}>
        V ABRA se výzvě přiřadí {Presentation.amount(@preview.source_payment_amount)}.
        Případný přeplatek zůstane na bankovním pohybu.
      </p>
      <button
        id={@confirm_id}
        class="btn btn-primary mt-4"
        phx-click="confirm-payment"
        phx-target={@target}
        phx-disable-with="Potvrzuji…"
      >{if @preview.document.kind == "final",
        do: "Potvrdit doplatek a spárovat fakturu",
        else: "Potvrdit zálohu a vystavit ZDD"}</button>
    </div>
    """
  end

  attr :document, :map, required: true
  attr :statuses, :list, default: []

  def abra_status(assigns) do
    ~H"""
    <div id={"abra-status-#{@document.id}"} class="mt-2 space-y-1 text-sm">
      <p :if={@statuses == []} class="text-primary-400">
        ABRA: {cond do
          @document.kind == "correction" -> "Opravu vyřešte s účetní"
          @document.kind == "tax_receipt" -> "ZDD bez bankovního přenosu"
          true -> "Nepřeneseno"
        end}
      </p>
      <div :for={status <- @statuses}>
        <.billing_info
          :if={status.state == "synced" and is_nil(status.error)}
          id={"abra-transfer-info-#{@document.id}-#{status.category}"}
          label="Podrobnosti přenosu do ABRA"
        >
          ABRA {if status.category == "payment", do: "· platba a vazby", else: "· doklad"}: {CozyCheckout.Abra.Transfers.label(
            status.state
          )}
        </.billing_info>
        <p
          :if={status.state != "synced" or not is_nil(status.error)}
          class={
            if status.state in ["failed", "conflict", "retrying"],
              do: "text-red-700",
              else: "text-primary-500"
          }
        >
          ABRA {if status.category == "payment", do: "· platba a vazby", else: "· doklad"}: {CozyCheckout.Abra.Transfers.label(
            status.state
          )}
        </p>
        <p :if={status.error} class="text-sm">{status.error}</p>
        <.link
          :if={status.state in ["failed", "conflict", "retrying", "waiting", "outdated"]}
          navigate={
            if status.state == "waiting",
              do: ~p"/admin/billing/transfers?mode=pending",
              else: ~p"/admin/billing/transfers"
          }
          class="link"
        >Řešit přenos</.link>
      </div>
    </div>
    """
  end

  attr :id, :string, default: "abra-balance-freshness"
  attr :checked_at, :any, required: true
  attr :error, :any, default: nil

  def abra_balance_freshness(assigns) do
    assigns =
      assign(
        assigns,
        :stale?,
        CozyCheckout.Abra.PaymentStatus.stale?(%{
          checked_at: assigns.checked_at,
          error: assigns.error
        })
      )

    ~H"""
    <span class="inline-flex items-center gap-1">
      <.billing_info id={@id} label="Zdroj a aktuálnost úhrad">
        Zdroj úhrad: ABRA · poslední ověření <time datetime={DateTime.to_iso8601(@checked_at)}>před {max(div(DateTime.diff(DateTime.utc_now(), @checked_at), 60), 0)} min</time>.
      </.billing_info>
      <span :if={@stale?} class="text-amber-700">Údaje mohou být neaktuální. Znovu ověřte úhrady.</span>
    </span>
    """
  end

  attr :status, :map, required: true

  def abra_payment_status(assigns) do
    assigns =
      assign(assigns, :payment_state, CozyCheckout.Abra.PaymentStatus.state(assigns.status))

    ~H"""
    <div id={"abra-payment-#{@status.document_id}"} class="mt-2 space-y-1 text-sm">
      <p :if={@payment_state} class="font-semibold">
        Úhrada dokladu v ABRA: {CozyCheckout.Billing.BookingSummary.label(@payment_state)} · {Presentation.balance_label(
          @status.payment_remaining
        )}: {Presentation.balance_amount(@status.payment_remaining)}
      </p>
      <p :if={!@payment_state}>Úhrada v ABRA zatím nebyla ověřena.</p>
      <.abra_balance_freshness
        :if={@status.payment_checked_at}
        id={"abra-freshness-#{@status.document_id}"}
        checked_at={@status.payment_checked_at}
        error={@status.payment_error}
      />
      <p :if={@status.payment_error} class="text-amber-700">{@status.payment_error}</p>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :document, :map, required: true

  def advance_breakdown(assigns) do
    assigns = assign(assigns, :calculation, Presentation.advance_breakdown(assigns.document))

    ~H"""
    <section :if={@calculation} id={@id} class={["space-y-3"]}>
      <h3 class={["font-semibold"]}>Rozpis pobytu a objednaných služeb</h3>
      <div class={["overflow-x-auto rounded-lg border border-secondary-200"]}>
        <table class={["table w-full min-w-[640px] text-sm"]}>
          <thead>
            <tr>
              <th>Položka</th><th class={["text-right"]}>Osob / množství</th>
              <th class={["text-right"]}>Nocí / jednotek</th>
              <th class={["text-right"]}>Jedn. cena s DPH</th>
              <th class={["text-right"]}>Celkem s DPH</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={line <- @calculation["lines"]}>
              <td>{line["name"]}</td>
              <td class={["text-right tabular-nums"]}>{Presentation.number(line["quantity"])}</td>
              <td class={["text-right tabular-nums"]}>{Presentation.number(line["nights"])}</td>
              <td class={["whitespace-nowrap text-right tabular-nums"]}>
                {Presentation.amount(Presentation.gross_unit_price(line))}
              </td>
              <td class={["whitespace-nowrap text-right font-medium tabular-nums"]}>
                {Presentation.amount(line["gross"])}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p class={["text-right font-semibold"]}>
        Celková cena pobytu: {Presentation.amount(@calculation["stay_total"])}
      </p>
      <p class={["text-xs text-primary-400"]}>
        Ceny jsou včetně DPH. Částky jsou zaokrouhlené na haléře.
      </p>
      <div class={["rounded-lg border border-secondary-200 bg-secondary-50 p-4"]}>
        <h3 class={["font-semibold"]}>Výpočet zálohy</h3>
        <p class={["mt-1 tabular-nums"]}>{Presentation.advance_explanation(@calculation)}</p>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :form, :any, required: true
  attr :error, :string, default: nil

  def email_form(assigns) do
    ~H"""
    <div class="space-y-4">
      <p :if={@error} id={@id <> "-error"} role="alert" class="alert alert-error">{@error}</p>
      <.form for={@form} id={@id} phx-submit="email" class="space-y-4">
        <input type="hidden" name="email[request_id]" value={@form[:request_id].value} />
        <.input field={@form[:recipient]} type="email" label="Příjemce" required />
        <.input field={@form[:subject]} label="Předmět" required />
        <.input field={@form[:body]} type="textarea" label="Zpráva" rows="5" required />
        <.input
          field={@form[:consent]}
          type="checkbox"
          label="Odběratel souhlasí s elektronickou podobou dokladu"
        />
        <button class="btn btn-primary w-full sm:w-auto" phx-disable-with="Zařazuji…">
          <.icon name="hero-envelope" class="size-4" />Odeslat s PDF
        </button>
      </.form>
      <p class="text-sm text-primary-400">E-mail bude zařazen k odeslání s uloženým PDF dokladu.</p>
    </div>
    """
  end
end
