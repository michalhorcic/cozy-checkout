defmodule CozyCheckout.Correspondence.ReplySuggestions do
  @moduledoc "Read-only AI context and explicit, version-checked adoption into a draft."
  import Ecto.Query
  alias CozyCheckout.Repo

  alias CozyCheckout.Correspondence.{
    Assignment,
    Draft,
    Drafts,
    Message,
    Outbox,
    ReplyAI,
    Threading
  }

  def prepare(%Draft{message_id: nil}, _scope, _intent), do: {:error, :unavailable}

  def prepare(%Draft{} = draft, scope, intent) do
    Repo.transact(fn ->
      Threading.lock!()
      prepare_locked(draft, scope, intent)
    end)
  end

  defp prepare_locked(draft, scope, intent) do
    with true <- ReplyAI.enabled?(),
         true <- is_binary(intent) and String.length(intent) <= 1000,
         %Draft{lock_version: version} <- Repo.get(Draft, draft.id),
         true <- version == draft.lock_version and not Outbox.frozen?(draft.id),
         messages when messages != [] <- messages(draft.message_id, scope) do
      {:ok,
       %{
         draft_id: draft.id,
         version: version,
         message_id: draft.message_id,
         context: %{
           messages: Enum.sort_by(messages, & &1.sent_at, DateTime),
           verified_booking: booking(draft.message_id),
           context_is_partial: true
         },
         intent: intent
       }}
    else
      _ -> {:error, :unavailable}
    end
  end

  def generate(snapshot) do
    with {:ok, result} <- ReplyAI.generate(snapshot.context, snapshot.intent) do
      {:ok, Map.merge(Map.take(snapshot, [:draft_id, :version, :message_id]), result)}
    end
  end

  def adopt(%Draft{} = draft, scope, suggestion) do
    if draft.id == suggestion.draft_id and draft.message_id == suggestion.message_id and
         draft.lock_version == suggestion.version do
      Drafts.save(draft, scope, %{body: suggestion.body})
    else
      {:error, :stale_draft}
    end
  end

  defp messages(source_id, scope) do
    visible = Drafts.source_query(source_id, scope)

    Repo.all(
      from m in Message,
        join: source in Message,
        on: source.id == ^source_id and source.conversation_id == m.conversation_id,
        join: allowed in subquery(visible),
        on: allowed.id == source.id,
        left_join: sa in Assignment,
        on: sa.message_id == source.id,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        where:
          (is_nil(a.id) or not a.irrelevant) and
            (a.booking_id == sa.booking_id or (is_nil(a.booking_id) and is_nil(sa.booking_id))),
        order_by: [
          desc: fragment("? = ?", m.id, type(^source_id, :binary_id)),
          desc: m.sent_at,
          desc: m.id
        ],
        limit: 8,
        select: %{
          source: m.id == ^source_id,
          direction: m.direction,
          sent_at: m.sent_at,
          subject: fragment("left(?, 200)", m.subject),
          text: fragment("left(?, 2800)", m.text_body)
        }
    )
  end

  defp booking(source_id) do
    Repo.one(
      from a in Assignment,
        join: b in CozyCheckout.Bookings.Booking,
        on: b.id == a.booking_id,
        where: a.message_id == ^source_id and not a.irrelevant and is_nil(b.deleted_at),
        select:
          map(b, [
            :check_in_date,
            :check_out_date,
            :status,
            :adults,
            :children,
            :infants,
            :unclassified_guests
          ])
    )
  end
end
