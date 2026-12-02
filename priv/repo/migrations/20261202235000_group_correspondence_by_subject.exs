defmodule CozyCheckout.Repo.Migrations.GroupCorrespondenceBySubject do
  use Ecto.Migration

  def up do
    # Keep one normalization rule for historical data and subsequent imports.
    execute ~S"""
    CREATE FUNCTION correspondence_thread_subject(subject text) RETURNS text
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT CASE WHEN length(cleaned) BETWEEN 1 AND 512 THEN cleaned END
      FROM (
        SELECT btrim(regexp_replace(
          regexp_replace(lower(regexp_replace(coalesce(subject, ''), '[[:space:]]+', ' ', 'g')),
            '^( *(re|fw|fwd|aw|wg|odp|př|sv|vs)(\[[0-9]+\])? *: *)+', '', 'i'),
          '[[:space:]]+', ' ', 'g')) AS cleaned
      ) normalized
    $$
    """

    execute """
    CREATE FUNCTION correspondence_thread_contacts(direction text, sender jsonb, recipients jsonb[])
    RETURNS text[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT coalesce(array_agg(DISTINCT address ORDER BY address), ARRAY[]::text[])
      FROM (
        SELECT lower(btrim(contact->>'address')) AS address
        FROM unnest(CASE WHEN direction = 'incoming' THEN ARRAY[sender] ELSE recipients END) contact
      ) contacts
      WHERE address IS NOT NULL AND address <> ''
    $$
    """

    create index(:correspondence_messages, ["correspondence_thread_subject(subject)", :sent_at],
             name: :correspondence_messages_thread_subject_index
           )

    # Set-based label propagation: no query per message and no quadratic recursive
    # transitive-closure materialization. Manual repairs and collisions stay untouched.
    execute """
    CREATE FUNCTION correspondence_regroup_subjects() RETURNS void LANGUAGE plpgsql AS $$
    DECLARE changed integer;
    BEGIN
      PERFORM pg_advisory_xact_lock(hashtextextended('correspondence_threads', 0));
      CREATE TEMP TABLE correspondence_subject_edges ON COMMIT DROP AS
        WITH eligible AS MATERIALIZED (
          SELECT m.id, m.conversation_id, m.sent_at,
            correspondence_thread_subject(m.subject) AS subject_key,
            correspondence_thread_contacts(m.direction, m.sender, m.recipients) AS contacts
          FROM correspondence_messages m
          JOIN correspondence_conversations c ON c.id = m.conversation_id AND NOT c.manual
          WHERE NOT EXISTS (
            SELECT 1 FROM correspondence_messages d
            WHERE d.normalized_message_id = m.normalized_message_id AND d.id <> m.id
          )
          AND NOT EXISTS (
            SELECT 1 FROM correspondence_messages d
            WHERE d.normalized_message_id = ANY(m.in_reply_to || m.reference_ids)
            GROUP BY d.normalized_message_id HAVING count(*) > 1
          )
        )
        SELECT DISTINCT a.conversation_id AS source, b.conversation_id AS target
        FROM eligible a JOIN eligible b ON a.id < b.id
          AND a.subject_key = b.subject_key AND a.contacts && b.contacts
          AND b.sent_at BETWEEN a.sent_at - interval '30 days' AND a.sent_at + interval '30 days'
        WHERE a.conversation_id <> b.conversation_id;

      CREATE TEMP TABLE correspondence_subject_groups ON COMMIT DROP AS
        SELECT id, id::text AS label FROM correspondence_conversations WHERE NOT manual;
      ALTER TABLE correspondence_subject_groups ADD PRIMARY KEY (id);
      CREATE INDEX ON correspondence_subject_edges (source);
      CREATE INDEX ON correspondence_subject_edges (target);

      LOOP
        WITH neighbors AS (
          SELECT e.source AS id, g.label
          FROM correspondence_subject_edges e JOIN correspondence_subject_groups g ON g.id = e.target
          UNION ALL
          SELECT e.target AS id, g.label
          FROM correspondence_subject_edges e JOIN correspondence_subject_groups g ON g.id = e.source
        ), labels AS (SELECT id, min(label) AS label FROM neighbors GROUP BY id)
        UPDATE correspondence_subject_groups g SET label = l.label FROM labels l
        WHERE g.id = l.id AND l.label < g.label;
        GET DIAGNOSTICS changed = ROW_COUNT;
        EXIT WHEN changed = 0;
      END LOOP;

      -- Match Workflow.combine!: visible active work takes priority over done,
      -- and an unsnoozed conversation must remain visible after merging.
      WITH merged AS (
        SELECT label::uuid AS target FROM correspondence_subject_groups
        GROUP BY label HAVING count(*) > 1
      ), visible AS (
        SELECT DISTINCT m.conversation_id FROM correspondence_messages m
        LEFT JOIN correspondence_assignments a ON a.message_id = m.id
        WHERE a.id IS NULL OR NOT a.irrelevant
      ), summaries AS (
        SELECT merged.target,
          CASE WHEN bool_or(c.work_state = 'needs_reply') THEN 'needs_reply'
               WHEN bool_or(c.work_state = 'waiting_guest') THEN 'waiting_guest'
               ELSE 'done' END AS state,
          CASE WHEN bool_or(c.work_state <> 'done' AND c.remind_at IS NULL) THEN NULL
               ELSE min(c.remind_at) FILTER (WHERE c.work_state <> 'done') END AS reminder
        FROM merged JOIN correspondence_subject_groups g ON g.label::uuid = merged.target
        LEFT JOIN correspondence_conversations c ON c.id = g.id
          AND c.id IN (SELECT conversation_id FROM visible)
        GROUP BY merged.target
      )
      UPDATE correspondence_conversations c SET work_state = s.state, remind_at = s.reminder,
        work_source = 'thread_merge', work_changed_at = timezone('UTC', now()),
        updated_at = timezone('UTC', now())
      FROM summaries s WHERE c.id = s.target;

      UPDATE correspondence_messages m SET conversation_id = g.label::uuid,
        updated_at = timezone('UTC', now())
      FROM correspondence_subject_groups g
      WHERE m.conversation_id = g.id AND m.conversation_id <> g.label::uuid;
      DROP TABLE correspondence_subject_edges, correspondence_subject_groups;
    END
    $$
    """

    execute "SELECT correspondence_regroup_subjects()"
  end

  def down do
    # Merged conversations cannot be reconstructed without undoing later manual repairs.
    execute "DROP FUNCTION correspondence_regroup_subjects()"
    drop index(:correspondence_messages, [], name: :correspondence_messages_thread_subject_index)
    execute "DROP FUNCTION correspondence_thread_contacts(text, jsonb, jsonb[])"
    execute "DROP FUNCTION correspondence_thread_subject(text)"
  end
end
