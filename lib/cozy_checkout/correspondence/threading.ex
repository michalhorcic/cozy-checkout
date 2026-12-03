defmodule CozyCheckout.Correspondence.Threading do
  @moduledoc "Header and subject grouping, serialized with explicit manual repairs."
  import Ecto.Query
  alias CozyCheckout.Repo
  alias CozyCheckout.Correspondence.{Conversation, Message}

  def lock! do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended('correspondence_threads', 0))")
  end

  def attach!(id, attrs) do
    lock!()
    message = Repo.get!(Message, id)

    conversation =
      if message.conversation_id,
        do: Repo.get!(Conversation, message.conversation_id),
        else: Repo.insert!(%Conversation{})

    changes =
      Map.take(attrs, [
        :normalized_message_id,
        :in_reply_to,
        :reference_ids,
        :thread_headers_loaded
      ])

    # Stored headers can be supplemented once. Reimports never alter manual grouping.
    changes = if message.thread_headers_loaded, do: %{}, else: changes

    changes =
      if changes[:thread_headers_loaded],
        do: Map.put(changes, :thread_headers_error, nil),
        else: changes

    # Reply metadata was not stored by the original importer. Supplement only
    # missing fields from a fingerprint-verified import/backfill, independently
    # of threading's once-only initialization. Never overwrite stored values.
    reply_metadata =
      attrs
      |> Map.take([:reply_to, :to_recipients, :cc_recipients])
      |> Map.filter(fn {field, value} -> is_nil(Map.get(message, field)) and is_list(value) end)

    changes = Map.merge(changes, reply_metadata)

    changes =
      if map_size(reply_metadata) > 0,
        do: Map.put(changes, :thread_headers_error, nil),
        else: changes

    message =
      message
      |> Ecto.Changeset.change(Map.put(changes, :conversation_id, conversation.id))
      |> Repo.update!()

    unless conversation.manual, do: reconcile(message)
    final = Repo.get!(Message, id)
    CozyCheckout.Correspondence.Workflow.initialize!(final)
    Repo.get!(Message, id)
  end

  defp reconcile(message) do
    refs =
      Enum.uniq(message.in_reply_to ++ Enum.reverse(message.reference_ids))
      |> Enum.reject(&(&1 == message.normalized_message_id))

    parents =
      Repo.all(
        from m in Message,
          where: m.normalized_message_id in ^refs,
          select: {m.normalized_message_id, m.conversation_id}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    # Ambiguous identifiers are never an automatic anchor.
    parent =
      Enum.find_value(refs, fn ref ->
        case parents[ref] do
          [id] -> id
          _ -> nil
        end
      end)

    duplicate? =
      message.normalized_message_id &&
        Repo.aggregate(
          from(m in Message, where: m.normalized_message_id == ^message.normalized_message_id),
          :count
        ) > 1

    children =
      if message.normalized_message_id && !duplicate? do
        Repo.all(
          from m in Message,
            where:
              m.id != ^message.id and
                (fragment("? = ANY(?)", ^message.normalized_message_id, m.in_reply_to) or
                   fragment("? = ANY(?)", ^message.normalized_message_id, m.reference_ids)),
            select: %{
              conversation_id: m.conversation_id,
              in_reply_to: m.in_reply_to,
              reference_ids: m.reference_ids
            }
        )
        |> Enum.filter(fn child ->
          child.in_reply_to == [message.normalized_message_id] or
            (child.in_reply_to == [] and
               List.last(child.reference_ids) == message.normalized_message_id)
        end)
        |> Enum.map(& &1.conversation_id)
      else
        []
      end

    # A colliding Message-ID stays standalone even when it carries copied References.
    unless duplicate? do
      ambiguous_reference? = Enum.any?(parents, fn {_, ids} -> length(ids) > 1 end)
      subjects = if ambiguous_reference?, do: [], else: subject_conversations(message)

      ids =
        [message.conversation_id, parent | children ++ subjects]
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()

      conversations = Repo.all(from c in Conversation, where: c.id in ^ids)
      manual = Enum.filter(conversations, & &1.manual)

      if length(manual) <= 1 do
        target =
          if manual == [],
            do: parent || List.first(children) || List.first(subjects) || message.conversation_id,
            else: hd(manual).id

        if Enum.any?(ids, &(&1 != target)),
          do: CozyCheckout.Correspondence.Workflow.combine!(ids, target)

        Repo.update_all(
          from(m in Message, where: m.conversation_id in ^ids and m.conversation_id != ^target),
          set: [conversation_id: target, updated_at: DateTime.utc_now()]
        )
      end
    end
  end

  defp subject_conversations(message) do
    Repo.all(
      from m in Message,
        join: current in Message,
        on: current.id == ^message.id,
        join: c in Conversation,
        on: c.id == m.conversation_id and not c.manual,
        where: m.id != current.id,
        where:
          fragment("correspondence_thread_subject(?)", m.subject) ==
            fragment("correspondence_thread_subject(?)", current.subject),
        where:
          fragment(
            "correspondence_thread_contacts(?, ?, ?) && correspondence_thread_contacts(?, ?, ?)",
            m.direction,
            m.sender,
            m.recipients,
            current.direction,
            current.sender,
            current.recipients
          ),
        where:
          fragment(
            "? BETWEEN ? - interval '30 days' AND ? + interval '30 days'",
            m.sent_at,
            current.sent_at,
            current.sent_at
          ),
        where:
          fragment(
            "NOT EXISTS (SELECT 1 FROM correspondence_messages d WHERE d.normalized_message_id = ? AND d.id <> ?)",
            m.normalized_message_id,
            m.id
          ),
        where:
          fragment(
            "NOT EXISTS (SELECT 1 FROM correspondence_messages d WHERE d.normalized_message_id = ANY(? || ?) GROUP BY d.normalized_message_id HAVING count(*) > 1)",
            m.in_reply_to,
            m.reference_ids
          ),
        distinct: true,
        order_by: m.conversation_id,
        select: m.conversation_id
    )
  end

  def split(message_id, expected_conversation) do
    Repo.transact(fn ->
      lock!()
      message = Repo.get!(Message, message_id)

      if message.conversation_id != expected_conversation do
        {:error, :stale_conversation}
      else
        Repo.update_all(from(c in Conversation, where: c.id == ^expected_conversation),
          set: [manual: true, updated_at: DateTime.utc_now()]
        )

        if Repo.aggregate(
             from(m in Message, where: m.conversation_id == ^expected_conversation),
             :count
           ) == 1 do
          {:ok, expected_conversation}
        else
          original = Repo.get!(Conversation, expected_conversation)

          target =
            Repo.insert!(%Conversation{
              manual: true,
              work_state: original.work_state,
              remind_at: original.remind_at,
              work_source: "thread_split",
              work_changed_at: DateTime.utc_now()
            })

          Repo.update!(Ecto.Changeset.change(message, conversation_id: target.id))
          {:ok, target.id}
        end
      end
    end)
  end

  def merge(source, target) when source != target do
    Repo.transact(fn ->
      lock!()
      Repo.get!(Conversation, source)
      Repo.get!(Conversation, target)
      CozyCheckout.Correspondence.Workflow.combine!([source, target], target)

      Repo.update_all(from(c in Conversation, where: c.id in ^[source, target]),
        set: [manual: true, updated_at: DateTime.utc_now()]
      )

      Repo.update_all(from(m in Message, where: m.conversation_id == ^source),
        set: [conversation_id: target, updated_at: DateTime.utc_now()]
      )

      {:ok, target}
    end)
  end
end
