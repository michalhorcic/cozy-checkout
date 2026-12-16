defmodule CozyCheckoutWeb.ReplyDraftComponent do
  use CozyCheckoutWeb, :live_component

  alias CozyCheckout.Correspondence.{
    Draft,
    Drafts,
    Outbox,
    ReplyAI,
    ReplyConfig,
    ReplySuggestions,
    SentCopies,
    Settings
  }

  @impl true
  def update(assigns, socket) do
    assigns = Map.put_new(assigns, :owner_module, CozyCheckoutWeb.CorrespondenceComponent)

    reset? =
      not Map.has_key?(socket.assigns, :draft) or
        socket.assigns[:message_id] != assigns.message_id or
        socket.assigns[:booking_id] != assigns.booking_id

    socket = assign(socket, assigns)

    socket =
      if get_in(socket.assigns, [:uploads, :mail_attachments]) do
        socket
      else
        allow_upload(socket, :mail_attachments,
          accept: :any,
          max_entries: 20,
          max_file_size: 15_000_000,
          auto_upload: true,
          progress: &upload_progress/3
        )
      end

    socket =
      if reset? do
        Enum.reduce(
          socket.assigns.uploads.mail_attachments.entries,
          socket,
          &cancel_upload(&2, :mail_attachments, &1.ref)
        )
      else
        socket
      end

    if reset? do
      case Drafts.open(assigns.message_id, assigns.booking_id) do
        {:ok, draft} ->
          source_attachments =
            if assigns.message_id == "new",
              do: [],
              else:
                CozyCheckout.Correspondence.Attachments.load(
                  assigns.message_id,
                  assigns.booking_id
                )

          recipients =
            case if assigns.message_id == "new",
                   do: {:ok, %{headers_available: true}},
                   else: Drafts.reply_recipients(assigns.message_id, assigns.booking_id, false) do
              {:ok, recipients} -> recipients
              _ -> %{headers_available: assigns.message_id == "new"}
            end

          {:ok,
           assign(socket,
             editor_recovery: 0,
             body_revision: 0,
             signature_revision: 0,
             editor_sequences: %{},
             ai_open: false,
             ai_suggestion: nil,
             ai_request: nil,
             ai_intent: "",
             ai_error: nil,
             draft: draft,
             source: Drafts.preview(assigns.message_id, assigns.booking_id),
             source_attachments: source_attachments,
             form: to_form(Draft.changeset(draft, %{})),
             headers_available: recipients.headers_available,
             error: nil,
             saved: true,
             conflict: false
           )
           |> refresh()}

        {:error, _} ->
          {:ok,
           assign(socket,
             draft: nil,
             source: nil,
             source_attachments: [],
             history: [],
             frozen: false,
             error: "Zpráva už není dostupná."
           )}
      end
    else
      {:ok, refresh(socket)}
    end
  end

  defp refresh(socket) do
    history = Outbox.history(socket.assigns.message_id, socket.assigns.booking_id)

    current =
      if socket.assigns.draft, do: Enum.find(history, &(&1.draft_id == socket.assigns.draft.id))

    from =
      case ReplyConfig.get() do
        {:ok, opts} -> opts[:from]
        :disabled -> nil
      end

    assign(socket,
      history:
        if(socket.assigns.message_id == "new",
          do: Enum.filter(history, &(&1 == current and &1.state != "accepted")),
          else: history
        ),
      frozen: not is_nil(current),
      from_address: from,
      can_start_new: current && current.state in ["accepted", "failed"],
      attachments_enabled: CozyCheckout.Correspondence.ManagedObjects.enabled?(),
      attachments:
        if(socket.assigns.draft,
          do: CozyCheckout.Correspondence.Attachments.list_draft(socket.assigns.draft.id),
          else: []
        )
    )
  end

  @impl true
  def handle_event(_, _, %{assigns: %{draft: nil}} = socket), do: {:noreply, socket}

  def handle_event("search-recipients", %{"query" => query}, socket) do
    matches =
      if socket.assigns.message_id == "new" and not socket.assigns.frozen and
           not socket.assigns.conflict,
         do: CozyCheckout.Guests.search_email_recipients(query),
         else: []

    {:reply, %{matches: matches}, socket}
  end

  def handle_event("save-draft", %{"intent" => "suggest", "draft" => attrs} = params, socket) do
    if socket.assigns.ai_request || socket.assigns.frozen || socket.assigns.conflict do
      {:noreply, socket}
    else
      socket = save(socket, attrs)
      intent = params["ai_intent"] || ""

      with true <- socket.assigns.saved,
           {:ok, snapshot} <-
             ReplySuggestions.prepare(socket.assigns.draft, socket.assigns.booking_id, intent) do
        request = {:reply_ai, socket.assigns.draft.id, make_ref()}

        {:noreply,
         socket
         |> assign(ai_request: request, ai_suggestion: nil, ai_error: nil, ai_intent: intent)
         |> start_async(request, fn -> ReplySuggestions.generate(snapshot) end)}
      else
        _ -> {:noreply, assign(socket, ai_error: "Návrh není dostupný. Pokračujte ručně.")}
      end
    end
  end

  def handle_event("save-draft", %{"intent" => "adopt", "draft" => attrs}, socket) do
    # Include submitted form values so a last keystroke cannot be lost even if
    # its phx-change has not yet been processed.
    socket = save_if_changed(socket, attrs)

    case socket.assigns.ai_suggestion do
      nil ->
        {:noreply, socket}

      suggestion ->
        if socket.assigns.saved and not socket.assigns.conflict do
          case ReplySuggestions.adopt(socket.assigns.draft, socket.assigns.booking_id, suggestion) do
            {:ok, draft} ->
              {:noreply,
               assign(socket,
                 draft: draft,
                 form: to_form(Draft.changeset(draft, %{})),
                 ai_suggestion: nil,
                 ai_error: nil,
                 body_revision: socket.assigns.body_revision + 1,
                 saved: true
               )}

            _ ->
              {:noreply,
               assign(socket, ai_error: "Koncept se změnil. Návrh nebyl převzat; vytvořte nový.")}
          end
        else
          {:noreply,
           assign(socket, ai_error: "Koncept se změnil. Návrh nebyl převzat; vytvořte nový.")}
        end
    end
  end

  def handle_event("toggle-ai", _, socket),
    do: {:noreply, assign(socket, ai_open: not socket.assigns.ai_open)}

  def handle_event("dismiss-suggestion", _, socket),
    do: {:noreply, assign(socket, ai_suggestion: nil, ai_error: nil)}

  def handle_event("save-draft", %{"intent" => "send", "draft" => attrs}, socket) do
    if socket.assigns.conflict or socket.assigns.uploads.mail_attachments.entries != [] do
      {:noreply,
       assign(socket, error: "Počkejte na dokončení příloh nebo je odeberte z uploadu.")}
    else
      case Outbox.enqueue(socket.assigns.draft, socket.assigns.booking_id, attrs) do
        {:ok, _} ->
          {:ok, draft} = Drafts.open(socket.assigns.message_id, socket.assigns.booking_id)
          {:noreply, socket |> assign(draft: draft, error: nil, saved: true) |> refresh()}

        {:error, :stale_draft} ->
          {:noreply,
           assign(socket, conflict: true, saved: false, error: send_error(:stale_draft))}

        {:error, error} ->
          {:noreply, socket |> save_if_changed(attrs) |> assign(error: send_error(error))}
      end
    end
  end

  def handle_event("cancel-attachment-upload", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :mail_attachments, ref)}

  def handle_event("remove-attachment", %{"id" => id}, socket) do
    case CozyCheckout.Correspondence.Attachments.remove(
           socket.assigns.draft,
           socket.assigns.booking_id,
           id
         ) do
      {:ok, draft} ->
        {:noreply,
         socket
         |> assign(draft: draft, form: to_form(Draft.changeset(draft, %{})), error: nil)
         |> refresh()}

      _ ->
        {:noreply, assign(socket, error: "Přílohu nelze odebrat. Znovu otevřete koncept.")}
    end
  end

  def handle_event("sent-copy", %{"id" => id, "action" => action}, socket)
      when action in ["save", "verify"] do
    action = if action == "save", do: :save, else: :verify
    {:noreply, outcome(socket, SentCopies.request(id, socket.assigns.booking_id, action))}
  end

  def handle_event("retry-reply", %{"id" => id}, socket) do
    {:noreply, outcome(socket, Outbox.retry(id, socket.assigns.booking_id))}
  end

  def handle_event("resolve-reply", %{"id" => id, "decision" => decision}, socket)
      when decision in ["accepted", "not_sent"] do
    action = if decision == "accepted", do: :accepted, else: :not_sent
    {:noreply, outcome(socket, Outbox.resolve(id, socket.assigns.booking_id, action))}
  end

  def handle_event("new-reply", _, socket) do
    with {:ok, _} <- Drafts.discard(socket.assigns.draft, socket.assigns.booking_id),
         {:ok, draft} <- Drafts.open(socket.assigns.message_id, socket.assigns.booking_id) do
      {:noreply,
       socket
       |> assign(
         body_revision: socket.assigns.body_revision + 1,
         signature_revision: socket.assigns.signature_revision + 1,
         ai_suggestion: nil,
         ai_request: nil,
         ai_error: nil,
         draft: draft,
         form: to_form(Draft.changeset(draft, %{})),
         saved: true,
         conflict: false,
         error: nil
       )
       |> refresh()}
    else
      _ -> {:noreply, assign(socket, error: "Nejdřív ověřte výsledek předchozího odeslání.")}
    end
  end

  def handle_event("save-draft", %{"intent" => "shared-signature", "draft" => attrs}, socket) do
    socket = save_if_changed(socket, attrs)

    if socket.assigns.saved and not socket.assigns.conflict do
      socket = save(socket, Settings.snapshot())
      {:noreply, assign(socket, signature_revision: socket.assigns.signature_revision + 1)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save-draft", %{"intent" => "template:" <> id, "draft" => attrs}, socket) do
    socket = save_if_changed(socket, attrs)

    if socket.assigns.saved and not socket.assigns.conflict do
      case Drafts.template(id, socket.assigns.message_id, socket.assigns.booking_id) do
        {:ok, body} ->
          socket = save(socket, %{body: body})
          {:noreply, assign(socket, body_revision: socket.assigns.body_revision + 1)}

        _ ->
          {:noreply, assign(socket, error: "Šablona není dostupná.")}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("save-draft", %{"draft" => attrs} = params, socket) do
    socket = assign(socket, ai_intent: params["ai_intent"] || socket.assigns.ai_intent)
    # A change in one editor must not replay an old value of the other editor
    # while an explicit server replacement is in flight. Submits/recovery still
    # include the complete form, including the last unsaved character.
    attrs =
      case params["_target"] do
        ["draft", field] -> Map.take(attrs, [field, field <> "_sequence"])
        ["ai_intent"] -> %{}
        _ -> attrs
      end

    {:noreply, if(attrs == %{}, do: socket, else: save(socket, attrs))}
  end

  def handle_event("recover-draft", %{"draft" => attrs}, socket) do
    socket = assign(socket, editor_recovery: socket.assigns.editor_recovery + 1)

    if attrs["lock_version"] == to_string(socket.assigns.draft.lock_version) do
      {:noreply, save(socket, attrs)}
    else
      {:noreply,
       assign(socket,
         conflict: true,
         saved: false,
         form: to_form(Draft.changeset(socket.assigns.draft, attrs)),
         editor_sequences: Map.take(attrs, ["body_html_sequence", "signature_html_sequence"]),
         error: "Koncept se mezitím změnil. Zkopírujte si rozepsaný text a znovu jej otevřete."
       )}
    end
  end

  def handle_event("reply-all", _, socket) do
    case Drafts.reply_recipients(socket.assigns.message_id, socket.assigns.booking_id, true) do
      {:ok, recipients} -> {:noreply, save(socket, Map.take(recipients, [:to, :cc]))}
      _ -> {:noreply, assign(socket, error: "Zpráva už není dostupná.")}
    end
  end

  def handle_event("discard-draft", _, socket) do
    case Drafts.discard(socket.assigns.draft, socket.assigns.booking_id) do
      {:ok, _} ->
        send_update(socket.assigns.owner_module,
          id: socket.assigns.owner_id,
          close_reply: true
        )

        {:noreply, socket}

      _ ->
        {:noreply, assign(socket, error: "Koncept se změnil. Znovu jej otevřete.")}
    end
  end

  defp upload_progress(:mail_attachments, entry, socket) do
    if entry.done? do
      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          result =
            with {:ok, bytes} <- File.read(path) do
              CozyCheckout.Correspondence.Attachments.upload(
                socket.assigns.draft,
                socket.assigns.booking_id,
                entry.client_name,
                bytes
              )
            end

          {:ok, result}
        end)

      case result do
        {:ok, draft} ->
          {:noreply,
           socket
           |> assign(draft: draft, form: to_form(Draft.changeset(draft, %{})), error: nil)
           |> refresh()}

        {:error, :stale_draft} ->
          {:noreply,
           assign(socket, conflict: true, saved: false, error: send_error(:stale_draft))}

        {:error, reason} ->
          {:noreply,
           assign(socket,
             error:
               CozyCheckout.Correspondence.Attachments.error_label(reason) ||
                 "Příloha nebyla uložena. Upload zopakujte."
           )}

        _ ->
          {:noreply, assign(socket, error: "Příloha nebyla uložena. Upload zopakujte.")}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_async(request, result, socket) do
    if socket.assigns.ai_request == request do
      socket = assign(socket, ai_request: nil)

      case result do
        {:ok, {:ok, suggestion}} ->
          {:noreply, assign(socket, ai_suggestion: suggestion, ai_error: nil)}

        _ ->
          {:noreply,
           assign(socket,
             ai_error: "AI návrh se nepodařil. Koncept zůstal zachován; můžete pokračovat ručně."
           )}
      end
    else
      {:noreply, socket}
    end
  end

  defp outcome(socket, {:ok, _}) do
    send(self(), :mail_changed)
    socket |> assign(error: nil) |> refresh()
  end

  defp outcome(socket, {:error, error}), do: assign(socket, error: send_error(error))

  defp send_error(:sent_copy_settling), do: "Počkejte pět minut od pokusu a nejprve ověřte kopii."

  defp send_error(:sent_copy_not_configured),
    do: "Zkontrolujte IMAP připojení a složku Odeslaná pošta."

  defp send_error(:sent_copy_destination_changed), do: "Změnil se účet nebo cílová složka kopie."

  defp send_error(:message_deleted),
    do: "Zpráva byla smazaná. Pro nové odeslání vytvořte nový e-mail."

  defp send_error(:attachment_limit),
    do: "Přílohy mohou mít dohromady nejvýše 15 MB a 20 souborů."

  defp send_error(:not_configured), do: "SMTP není nakonfigurované."
  defp send_error(:invalid_recipients), do: "Zkontrolujte Komu a Kopii (nejvýše 50 adres)."
  defp send_error(:missing_subject), do: "Doplňte předmět e-mailu."
  defp send_error(:empty_reply), do: "Doplňte předmět a text odpovědi."
  defp send_error(:missing_values), do: "Doplňte označené údaje v textu, podpisu a předmětu."
  defp send_error(:stale_draft), do: "Koncept se změnil v jiném okně. Znovu jej otevřete."
  defp send_error(:identity_changed), do: "Změnila se identita odesílatele."

  defp send_error(reason),
    do:
      CozyCheckout.Correspondence.Attachments.error_label(reason) ||
        "Odpověď nelze odeslat. Zkontrolujte údaje a aktuální stav."

  defp save(%{assigns: %{frozen: true}} = socket, _attrs), do: refresh(socket)

  defp save(%{assigns: %{conflict: true}} = socket, _attrs), do: socket

  defp save(socket, attrs) do
    case Drafts.save(socket.assigns.draft, socket.assigns.booking_id, attrs) do
      {:ok, draft} ->
        assign(socket,
          draft: draft,
          form: to_form(Draft.changeset(draft, %{})),
          saved: true,
          editor_sequences:
            Map.merge(
              socket.assigns.editor_sequences,
              Map.take(attrs, ["body_html_sequence", "signature_html_sequence"])
            ),
          error: nil
        )

      {:error, %Ecto.Changeset{} = cs} ->
        assign(socket,
          form: to_form(%{cs | action: :update}),
          saved: false,
          conflict: Keyword.has_key?(cs.errors, :base),
          error:
            "Koncept se nepodařilo uložit. Zkontrolujte údaje; při souběžné úpravě jej znovu otevřete."
        )

      _ ->
        assign(socket,
          saved: false,
          error: "Koncept se nepodařilo uložit. Zpráva už není dostupná."
        )
    end
  end

  defp save_if_changed(socket, attrs) do
    cs = Draft.changeset(socket.assigns.draft, attrs)
    candidate = Ecto.Changeset.apply_changes(cs)

    changed? =
      not cs.valid? or
        Enum.any?(
          [:to, :cc, :subject, :body, :signature, :body_html, :signature_html],
          fn field ->
            Map.get(candidate, field) != Map.get(socket.assigns.draft, field)
          end
        )

    if changed?,
      do: save(socket, attrs),
      else:
        assign(socket,
          editor_sequences:
            Map.merge(
              socket.assigns.editor_sequences,
              Map.take(attrs, ["body_html_sequence", "signature_html_sequence"])
            )
        )
  end

  defp local_time(time) do
    Calendar.strftime(time, "%d.%m. %Y %H:%M")
  end

  defp missing_values?(form) do
    Enum.any?([:body, :signature, :subject], fn field ->
      Regex.match?(~r/\{\{[^}]+\}\}/, Phoenix.HTML.Form.input_value(form, field) || "")
    end)
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :enabled, :boolean, required: true

  defp recipient_input(assigns) do
    ~H"""
    <div id={@field.id <> "-recipients"} phx-hook={@enabled && "MailRecipients"}>
      <.input
        field={@field}
        label={@label}
        autocomplete={@enabled && "off"}
        role={@enabled && "combobox"}
        aria-autocomplete={@enabled && "list"}
        aria-expanded={@enabled && "false"}
        aria-controls={@enabled && @field.id <> "-suggestions"}
        aria-describedby={@enabled && @field.id <> "-recipient-help"}
      />
      <div :if={@enabled} id={@field.id <> "-recipient-results"} phx-update="ignore">
        <div
          id={@field.id <> "-suggestions"}
          data-recipient-options
          role="listbox"
          aria-label={@label}
          hidden
        />
        <p data-recipient-status role="status" class="text-xs text-primary-400" />
      </div>
      <p :if={@enabled} id={@field.id <> "-recipient-help"} class="text-xs text-primary-400 mb-2">
        Hledejte hosta podle jména nebo e-mailu (alespoň 3 znaky). Více adres oddělte čárkou.
      </p>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section
      id={@id}
      phx-hook="MailReplyWorkspace"
      class={if @message_id == "new", do: "mail-compose-workspace", else: "mail-reply-workspace"}
      aria-label={if @message_id == "new", do: "Nový e-mail", else: "Koncept odpovědi"}
    >
      <article :if={@source} class="mail-reply-source" aria-label="Zpráva, na kterou odpovídáte">
        <header class="mail-reply-source-header">
          <p class="text-xs font-semibold text-primary-400">Odpovídáte na zprávu</p>
          <h4 class="font-semibold break-words">
            {if @source.subject in [nil, ""], do: "Bez předmětu", else: @source.subject}
          </h4>
          <p class="text-sm break-words">
            Od: {@source.sender["name"]} &lt;{@source.sender["address"]}&gt;
          </p>
          <p class="mail-reply-source-recipients text-xs break-words">
            Komu: {Enum.map_join(@source.recipients, ", ", & &1["address"])}
          </p>
          <time class="text-xs text-primary-400">{local_time(@source.local_time)}</time>
        </header>
        <div class="mail-message-body">
          <CozyCheckoutWeb.MailRichText.message
            id={@id <> "-source-content"}
            text={@source.text}
            html={@source.html}
          />
        </div>
        <CozyCheckoutWeb.MailAttachments.files
          items={@source_attachments}
          scope={@booking_id}
          expected={@source.has_attachments}
        />
      </article>
      <div class="mail-reply-editor">
        <div class="flex items-center justify-between gap-2">
          <h4 class="font-semibold">
            {if @message_id == "new",
              do: "Nový e-mail",
              else: if(@frozen, do: "Odpověď", else: "Koncept odpovědi")}
          </h4>
          <button
            type="button"
            class="mail-icon-button"
            phx-click="close-reply"
            phx-target={@owner_target}
            aria-label="Zavřít koncept"
            title="Zavřít koncept"
          ><.icon name="hero-x-mark" class="size-4" /></button>
        </div>
        <p :if={@error} role="alert" class="text-error text-sm">{@error}</p>
        <div :if={@draft} class="mail-draft-content">
          <CozyCheckoutWeb.MailAttachments.files
            :if={@frozen}
            items={@attachments}
            scope={@booking_id}
          />
          <article
            :for={item <- @history}
            id={"reply-outbox-" <> item.id}
            class="my-3 rounded-lg border border-secondary-200 p-3 text-sm"
          >
            <div class="flex flex-wrap items-center justify-between gap-2">
              <strong>{Outbox.label(item.state)}</strong>
              <time class="text-xs text-primary-400">{local_time(item.local_time)}</time>
            </div>
            <p :if={item.state == "accepted"} class="text-xs text-primary-400">
              {if item.result_source == "manual_admin_pin",
                do: "Přijetí potvrzeno obsluhou",
                else: "Přijetí není potvrzením doručení"} · {SentCopies.label(item)}
            </p>
            <div
              :if={
                item.state == "accepted" && is_nil(item.deleted_sent_message_id) &&
                  is_nil(item.copy_seen_at) &&
                  item.sent_copy_state != "stored"
              }
              class="flex flex-wrap gap-2 mt-2"
            >
              <button
                :if={item.sent_copy_mode == "server" || item.sent_copy_state == "failed"}
                type="button"
                class="btn btn-sm mail-action"
                phx-click="sent-copy"
                phx-value-id={item.id}
                phx-value-action="save"
                phx-target={@myself}
                data-confirm="Uložit pouze kopii do Odeslané pošty? E-mail se znovu neodešle."
              >Uložit kopii</button>
              <button
                :if={item.sent_copy_state == "unknown"}
                type="button"
                class="btn btn-sm mail-action"
                phx-click="sent-copy"
                phx-value-id={item.id}
                phx-value-action="verify"
                phx-target={@myself}
              >Ověřit kopii</button>
              <button
                :if={item.sent_copy_state == "unknown" && SentCopies.settled?(item)}
                type="button"
                class="btn btn-sm mail-action"
                phx-click="sent-copy"
                phx-value-id={item.id}
                phx-value-action="save"
                phx-target={@myself}
                data-confirm="Po kontrole znovu uložit kopii? Před zápisem se ověří její existence. SMTP se neopakuje; při dřívějším nejasném výsledku nelze zcela vyloučit duplicitní kopii."
              >Znovu uložit kopii</button>
            </div>
            <p
              :if={
                item.state == "accepted" && is_nil(item.deleted_sent_message_id) &&
                  item.sent_copy_error
              }
              class="text-xs text-warning-dark"
            >
              {SentCopies.error_label(item.sent_copy_error)}
            </p>
            <p :if={item.error_category} class="text-xs text-warning-dark">
              {Outbox.error_label(item.error_category)}
            </p>
            <details class="mt-2">
              <summary class="cursor-pointer">{item.subject}</summary>
              <p class="break-all text-xs">Od: {item.from_address}</p>
              <p class="break-all text-xs">Komu: {Enum.join(item.to_addresses, ", ")}</p>
              <p :if={item.cc_addresses != []} class="break-all text-xs">
                Kopie: {Enum.join(item.cc_addresses, ", ")}
              </p>
              <CozyCheckoutWeb.MailRichText.message
                id={@id <> "-history-" <> item.id <> "-content"}
                text={item.body}
                html={item.html_body}
              />
            </details>
            <button
              :if={
                item.state == "failed" and is_nil(item.deleted_source_message_id) and
                  is_nil(item.deleted_sent_message_id)
              }
              type="button"
              class="btn btn-sm mail-action mt-2"
              phx-click="retry-reply"
              phx-value-id={item.id}
              phx-target={@myself}
            >Zkusit znovu</button>
            <div :if={item.state == "unknown"} class="flex flex-wrap gap-2 mt-2">
              <button
                type="button"
                class="btn btn-sm mail-action"
                phx-click="resolve-reply"
                phx-value-id={item.id}
                phx-value-decision="accepted"
                phx-target={@myself}
                data-confirm="Ověřili jste přijetí této konkrétní odpovědi v Odeslané poště nebo u poskytovatele?"
              >Potvrdit přijetí</button>
              <button
                type="button"
                class="btn btn-sm mail-action"
                phx-click="resolve-reply"
                phx-value-id={item.id}
                phx-value-decision="not_sent"
                phx-target={@myself}
                data-confirm="Ověřili jste, že tato odpověď nebyla přijata? Samotná chybějící kopie to nedokazuje. Potvrzení umožní nový pokus."
              >Potvrdit neodeslání</button>
            </div>
          </article>
          <button
            :if={@frozen && @can_start_new}
            type="button"
            class="btn btn-sm mail-action"
            phx-click="new-reply"
            phx-target={@myself}
          >{if @message_id == "new", do: "Další nový e-mail", else: "Nová odpověď"}</button>
          <p :if={!@headers_available && !@frozen} class="text-warning-dark text-xs">
            Starší hlavičky nejsou úplné. Zkontrolujte adresáty.
          </p>
          <.form
            :if={!@frozen}
            for={@form}
            id={@id <> "-form"}
            class={if @message_id == "new", do: "mail-compose-form"}
            data-mail-draft
            data-draft-owner={@owner_id}
            data-draft-source={@message_id}
            data-draft-scope={to_string(@booking_id)}
            phx-change="save-draft"
            phx-auto-recover="recover-draft"
            phx-submit="save-draft"
            phx-target={@myself}
          >
            <div class="mail-draft-scroll">
              <div class="mail-compose-headers">
                <p class="text-xs text-primary-400 mb-2">
                  Od: {@from_address || "SMTP není nakonfigurované"}
                </p>
                <input type="hidden" name="draft[lock_version]" value={@draft.lock_version} />
                <.recipient_input field={@form[:to]} label="Komu" enabled={@message_id == "new"} />
                <details
                  id={@id <> "-cc"}
                  phx-hook="ReservationDisclosure"
                  class="mail-compose-cc"
                  open={
                    @message_id != "new" || Phoenix.HTML.Form.input_value(@form, :cc) not in [nil, ""]
                  }
                  data-force-open={to_string(@form[:cc].errors != [])}
                >
                  <summary class="text-sm cursor-pointer">Kopie</summary>
                  <.recipient_input field={@form[:cc]} label="Kopie" enabled={@message_id == "new"} />
                </details>
                <button
                  :if={@message_id != "new"}
                  type="button"
                  class="btn btn-sm mail-action"
                  phx-click="reply-all"
                  phx-target={@myself}
                  data-confirm="Nahradit adresáty odpovědí všem?"
                >Odpovědět všem</button>
                <.input field={@form[:subject]} label="Předmět" />
              </div>
              <details :if={@message_id != "new"} class="my-2">
                <summary class="text-sm cursor-pointer">Šablony</summary>
                <button
                  :for={{id, label, _} <- Drafts.templates()}
                  type="submit"
                  class="btn btn-sm mail-action m-1"
                  name="intent"
                  value={"template:" <> id}
                  data-confirm="Nahradit text konceptu šablonou?"
                >{label}</button>
              </details>
              <div class="mail-compose-body">
                <CozyCheckoutWeb.MailRichText.editor
                  id={@id <> "-body-" <> @draft.id}
                  field={@form[:body_html]}
                  text={Phoenix.HTML.Form.input_value(@form, :body)}
                  label="Text"
                  autofocus={true}
                  recovery={@editor_recovery}
                  revision={@body_revision}
                  sequence={@editor_sequences["body_html_sequence"] || "0"}
                />
              </div>
              <div :if={ReplyAI.enabled?() and not is_nil(@draft.message_id)} class="my-2">
                <button
                  type="button"
                  class="text-sm cursor-pointer inline-flex items-center gap-1"
                  phx-click="toggle-ai"
                  phx-target={@myself}
                  aria-expanded={to_string(@ai_open)}
                >
                  <.icon
                    name={if @ai_open, do: "hero-chevron-up", else: "hero-chevron-down"}
                    class="size-3"
                  /> AI návrh odpovědi
                </button>
                <div :if={@ai_open}>
                  <.input
                    type="textarea"
                    name="ai_intent"
                    value={@ai_intent}
                    label="Záměr odpovědi (nepovinné)"
                    rows="2"
                    maxlength="1000"
                  />
                  <button
                    type="submit"
                    name="intent"
                    value="suggest"
                    class="btn btn-sm mail-action"
                    disabled={not is_nil(@ai_request) or @conflict}
                  >
                    {if @ai_request, do: "Navrhuji…", else: "Navrhnout odpověď"}
                  </button>
                  <p class="text-xs text-primary-400 mt-2">
                    AI dostane omezený výřez tohoto vlákna a termín, stav a počty přiřazeného pobytu. Bez příloh a fakturace.
                  </p>
                  <p :if={@ai_error} role="alert" class="text-sm text-warning-dark">{@ai_error}</p>
                  <div :if={@ai_suggestion} class="mt-2 text-sm">
                    <p class="text-warning-dark">
                      Návrh AI z neúplného kontextu. Ověřte termíny, údaje a sliby před odesláním.
                    </p>
                    <p :for={warning <- @ai_suggestion.warnings} class="text-warning-dark">
                      {warning}
                    </p>
                    <p :if={@ai_suggestion.version != @draft.lock_version} class="text-warning-dark">
                      Koncept se mezitím změnil. Vytvořte nový návrh.
                    </p>
                    <div class="whitespace-pre-wrap break-words my-2" data-ai-preview>
                      {@ai_suggestion.body}
                    </div>
                    <button
                      type="submit"
                      name="intent"
                      value="adopt"
                      class="btn btn-sm mail-action"
                      disabled={@conflict or @ai_suggestion.version != @draft.lock_version}
                    >Převzít do konceptu</button>
                    <button
                      type="button"
                      class="btn btn-sm btn-ghost"
                      phx-click="dismiss-suggestion"
                      phx-target={@myself}
                    >Zahodit návrh</button>
                  </div>
                </div>
              </div>
              <details
                id={@id <> "-signature-details"}
                phx-hook="ReservationDisclosure"
                class="mail-compose-signature"
                open={@message_id != "new"}
                data-force-open={to_string(@form[:signature_html].errors != [])}
              >
                <summary class="text-sm cursor-pointer">Upravit podpis</summary>
                <CozyCheckoutWeb.MailRichText.editor
                  id={@id <> "-signature-" <> @draft.id}
                  field={@form[:signature_html]}
                  text={Phoenix.HTML.Form.input_value(@form, :signature)}
                  label="Podpis"
                  recovery={@editor_recovery}
                  revision={@signature_revision}
                  sequence={@editor_sequences["signature_html_sequence"] || "0"}
                />
                <button
                  type="submit"
                  name="intent"
                  value="shared-signature"
                  class="btn btn-sm mail-action"
                  disabled={@conflict}
                  data-confirm="Nahradit podpis aktuálním společným podpisem?"
                >Použít společný podpis</button>
              </details>
              <details
                id={@id <> "-attachment-details"}
                phx-hook="ReservationDisclosure"
                class="mail-compose-attachments my-3"
                open={@message_id != "new" || @attachments != []}
                data-force-open={to_string(@uploads.mail_attachments.entries != [])}
              >
                <summary class="text-sm cursor-pointer">
                  Přílohy{if @attachments != [], do: " (#{length(@attachments)})"}
                </summary>
                <CozyCheckoutWeb.MailAttachments.files items={@attachments} scope={@booking_id} />
                <button
                  :for={file <- @attachments}
                  type="button"
                  class="btn btn-sm btn-ghost"
                  phx-click="remove-attachment"
                  phx-value-id={file.id}
                  phx-target={@myself}
                  disabled={@conflict}
                >
                  Odebrat {file.filename}
                </button>
                <p :if={@attachments != []} class="text-xs">Přílohy uloženy ke konceptu.</p>
                <label :if={@attachments_enabled && !@conflict} class="block text-sm my-2">
                  Přiložit soubory (celkem nejvýše 15 MB, 20 souborů)
                  <.live_file_input upload={@uploads.mail_attachments} />
                </label>
                <p :if={!@attachments_enabled} class="text-xs">
                  Přikládání souborů není zapnuté nebo není dostupné úložiště příloh.
                </p>
                <div :for={entry <- @uploads.mail_attachments.entries} class="text-sm my-1">
                  {entry.client_name} · {entry.progress} %
                  <span
                    :for={_error <- upload_errors(@uploads.mail_attachments, entry)}
                    class="text-error"
                  >Soubor nelze nahrát (limit 15 MB).</span>
                  <button
                    type="button"
                    phx-click="cancel-attachment-upload"
                    phx-target={@myself}
                    phx-value-ref={entry.ref}
                    class="btn btn-sm btn-ghost"
                  >Zrušit upload</button>
                </div>
                <p
                  :for={_error <- upload_errors(@uploads.mail_attachments)}
                  class="text-error text-sm"
                >
                  Vyberte nejvýše 20 souborů do 15 MB.
                </p>
              </details>
              <details class="my-3">
                <summary class="text-sm cursor-pointer">Náhled zprávy</summary>
                <CozyCheckoutWeb.MailRichText.content
                  text={Phoenix.HTML.Form.input_value(@form, :body)}
                  html={Phoenix.HTML.Form.input_value(@form, :body_html)}
                />
                <CozyCheckoutWeb.MailRichText.content
                  text={Phoenix.HTML.Form.input_value(@form, :signature)}
                  html={Phoenix.HTML.Form.input_value(@form, :signature_html)}
                />
              </details>
              <p :if={missing_values?(@form)} class="text-warning-dark text-xs">
                Doplňte označené údaje v textu, podpisu a předmětu.
              </p>
            </div>
            <div class="mail-draft-actions flex flex-wrap items-center gap-2">
              <button
                type="submit"
                name="intent"
                value="send"
                class="btn btn-sm btn-primary"
                disabled={
                  is_nil(@from_address) or @conflict or @uploads.mail_attachments.entries != []
                }
              >Odeslat</button>
              <button type="submit" name="intent" value="save" class="btn btn-sm mail-action">Uložit koncept</button>
              <span :if={@saved} data-draft-saved role="status" class="text-xs text-primary-400">Uloženo</span>
              <button
                type="button"
                class="btn btn-sm btn-ghost"
                phx-click="discard-draft"
                phx-target={@myself}
                data-confirm="Zahodit uložený koncept?"
              >Zahodit</button>
            </div>
          </.form>
        </div>
      </div>
    </section>
    """
  end
end
