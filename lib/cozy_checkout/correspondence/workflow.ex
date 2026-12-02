defmodule CozyCheckout.Correspondence.Workflow do
  @moduledoc "Shared work state. A persisted deadline is the reminder; no delivery job is required."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Assignment, Conversation, Message, Threading}

  def states,
    do: [
      {"Čeká na naši odpověď", "needs_reply"},
      {"Čekáme na hosta", "waiting_guest"},
      {"Vyřízeno", "done"}
    ]

  def label(state),
    do: Enum.find_value(states(), state, fn {label, value} -> if value == state, do: label end)

  def source_label("manual_admin_pin"), do: "Obsluha (společný PIN)"
  def source_label("migration"), do: "Výchozí stav při nasazení"
  def source_label("initial"), do: "První import konverzace"
  def source_label("incoming"), do: "Nová příchozí zpráva"
  def source_label("thread_merge"), do: "Sloučení konverzací"
  def source_label("thread_split"), do: "Rozdělení konverzace"
  def source_label(_), do: "Neznámý původ"

  def change(id, scope, attrs) do
    Repo.transact(fn ->
      Threading.lock!()
      visible = CozyCheckout.Correspondence.list_messages(scope, 1, "", false, id)

      if visible.entries == [] do
        {:error, :unavailable}
      else
        conversation = Repo.get!(Conversation, id)
        state = Map.get(attrs, :work_state, conversation.work_state)
        reminder = Map.get(attrs, :remind_at, conversation.remind_at)

        if not (state == "done" and not is_nil(Map.get(attrs, :remind_at))) and
             state in Enum.map(states(), &elem(&1, 1)) and
             (not Map.has_key?(attrs, :remind_at) or is_nil(reminder) or
                (is_struct(reminder, DateTime) and
                   DateTime.compare(reminder, DateTime.utc_now()) == :gt)) do
          save!(
            conversation,
            state,
            if(state == "done", do: nil, else: reminder),
            "manual_admin_pin"
          )

          {:ok, :changed}
        else
          {:error, :invalid}
        end
      end
    end)
  end

  # PostgreSQL already provides the project's IANA zone data. Reject both gaps
  # and folds rather than silently choosing one of two Prague wall-clock times.
  def parse_local(value) when is_binary(value) do
    with {:ok, naive} <-
           NaiveDateTime.from_iso8601(value <> if(byte_size(value) == 16, do: ":00", else: "")) do
      %{rows: rows} =
        Repo.query!(
          """
          WITH candidate AS (
            SELECT ($1::timestamp AT TIME ZONE 'Europe/Prague') + offset_value AS instant
            FROM unnest(ARRAY[interval '-1 hour', interval '0', interval '1 hour']) offset_value
          )
          SELECT timezone('UTC', instant) FROM candidate
          WHERE timezone('Europe/Prague', instant) = $1::timestamp
          """,
          [naive]
        )

      case rows do
        [[utc]] -> {:ok, DateTime.from_naive!(utc, "Etc/UTC")}
        _ -> {:error, :invalid_local_time}
      end
    else
      _ -> {:error, :invalid_local_time}
    end
  end

  def local(nil), do: ""
  def local(date), do: Calendar.strftime(date, "%d.%m. %Y %H:%M")

  # Only first insertion of a logical message can create work. Backfill and dedup cannot.
  def initialize!(message) do
    unless message.work_initialized do
      %{rows: [[activation]]} =
        Repo.query!("SELECT activated_at FROM correspondence_work_activation WHERE id = 1")

      received = message.mailbox_received_at || message.sent_at

      relevant =
        not Repo.exists?(
          from a in Assignment, where: a.message_id == ^message.id and a.irrelevant
        )

      conversation = Repo.get!(Conversation, message.conversation_id)

      cond do
        relevant and message.direction == "incoming" and
            NaiveDateTime.compare(DateTime.to_naive(received), activation) != :lt ->
          save!(conversation, "needs_reply", nil, "incoming")

        is_nil(conversation.work_changed_at) ->
          save!(conversation, conversation.work_state, conversation.remind_at, "initial")

        true ->
          :ok
      end

      Repo.update!(Ecto.Changeset.change(message, work_initialized: true))
    end
  end

  def combine!(ids, target) do
    visible =
      from m in Message,
        left_join: a in Assignment,
        on: a.message_id == m.id,
        where: is_nil(a.id) or not a.irrelevant,
        select: m.conversation_id

    conversations =
      Repo.all(from c in Conversation, where: c.id in ^ids and c.id in subquery(visible))

    active = Enum.reject(conversations, &(&1.work_state == "done"))

    state =
      cond do
        Enum.any?(active, &(&1.work_state == "needs_reply")) -> "needs_reply"
        active != [] -> "waiting_guest"
        true -> "done"
      end

    reminders = Enum.map(active, & &1.remind_at) |> Enum.reject(&is_nil/1)
    # An already visible active conversation must never be hidden by a merge.
    reminder =
      if Enum.any?(active, &is_nil(&1.remind_at)),
        do: nil,
        else: Enum.min(reminders, DateTime, fn -> nil end)

    save!(Repo.get!(Conversation, target), state, reminder, "thread_merge")
  end

  defp save!(conversation, state, reminder, source) do
    conversation
    |> Ecto.Changeset.change(
      work_state: state,
      remind_at: reminder,
      work_source: source,
      work_changed_at: DateTime.utc_now()
    )
    |> Repo.update!()
  end
end
