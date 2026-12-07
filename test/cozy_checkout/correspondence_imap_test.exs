defmodule CozyCheckout.CorrespondenceIMAPTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Correspondence.IMAP

  defmodule Transport do
    import Kernel, except: [send: 2]
    import ExUnit.Assertions

    def connect(host, 993, tls, 15_000) do
      assert host == ~c"imap.invalid"
      assert tls[:verify] == :verify_peer
      assert tls[:server_name_indication] == host
      assert tls[:cacerts] != []
      assert tls[:active] == false
      assert is_function(tls[:customize_hostname_check][:match_fun], 2)
      Process.put(:responses, ["* OK test IMAP\r\n"])
      {:ok, :socket}
    end

    def send(:socket, data) do
      [{expected, replies} | rest] = Process.get(:script)

      expected =
        case expected do
          {:wire, wire} -> wire
          command -> "C " <> command <> "\r\n"
        end

      assert IO.iodata_to_binary(data) == expected
      Process.put(:script, rest)
      Process.put(:responses, Process.get(:responses, []) ++ replies)
      :ok
    end

    def recv(:socket, size, 15_000) do
      [reply | rest] = Process.get(:responses)
      Process.put(:responses, rest)

      case reply do
        {:error, _} ->
          reply

        reply ->
          if size > 0, do: assert(byte_size(reply) == size)
          {:ok, reply}
      end
    end

    def setopts(:socket, opts) do
      assert opts[:packet] in [:line, :raw]
      :ok
    end

    def close(:socket), do: Process.put(:closed, true)
  end

  defp opts do
    [
      host: "imap.invalid",
      port: 993,
      username: "reader",
      password: "p\\\"ass",
      transport: Transport
    ]
  end

  defp opening(next_uid \\ 8) do
    [
      {"LOGIN \"reader\" \"p\\\\\\\"ass\"", ["C OK authenticated\r\n"]},
      {"EXAMINE \"Sent Items\"",
       [
         "* OK [UIDVALIDITY 42]\r\n",
         "* OK [UIDNEXT #{next_uid}]\r\n",
         "C OK [READ-ONLY] examined\r\n"
       ]}
    ]
  end

  test "managed folder requires UIDPLUS and writable SELECT with tagged confirmation" do
    Process.put(:script, deletion_opening())
    assert {:ok, client} = IMAP.open_managed(opts(), "Sent Items")
    assert client.uid_validity == 42
    assert Process.get(:script) == []
    IMAP.close(client)

    Process.put(
      :script,
      opening() ++ [{"CAPABILITY", ["* CAPABILITY IMAP4rev1\r\n", "C OK capabilities\r\n"]}]
    )

    assert {:error, :managed_folder_uidplus_required} = IMAP.open_managed(opts(), "Sent Items")
    assert Process.get(:closed)
  end

  test "managed folder distinguishes missing folder and read-only access" do
    Process.put(
      :script,
      Enum.take(opening(), 1) ++
        [
          {"EXAMINE \"Sent Items\"", ["C NO missing folder\r\n"]}
        ]
    )

    assert {:error, :imap_examine_failed} = IMAP.open_managed(opts(), "Sent Items")
    assert Process.get(:closed)

    Process.put(
      :script,
      opening() ++
        [
          {"CAPABILITY", ["* CAPABILITY IMAP4rev1 UIDPLUS\r\n", "C OK capabilities\r\n"]},
          {"SELECT \"Sent Items\"",
           ["* OK [UIDVALIDITY 42]\r\n", "C OK [READ-ONLY] selected\r\n"]}
        ]
    )

    assert {:error, :managed_folder_read_only} = IMAP.open_managed(opts(), "Sent Items")
    assert Process.get(:closed)
  end

  test "part fetch uses bounded BODY.PEEK and rejects invalid locators and missing UID identity" do
    Process.put(
      :script,
      opening() ++
        [
          {"UID FETCH 7 (UID BODY.PEEK[2.1]<0.101>)",
           ["* 1 FETCH (UID 7 BODY[2.1]<0> {4}\r\n", "YQ==", ")\r\n", "C OK fetched\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")
    assert {:ok, "YQ=="} = IMAP.fetch_part(client, 7, "2.1", 100)
    assert {:error, :attachment_unavailable} = IMAP.fetch_part(client, 7, "2] FLAGS", 100)
    assert Process.get(:script) == []
    IMAP.close(client)

    Process.put(
      :script,
      opening() ++
        [
          {"UID FETCH 7 (UID BODY.PEEK[2]<0.101>)",
           ["* 1 FETCH (UID 8 BODY[2]<0> {4}\r\n", "YQ==", ")\r\n", "C OK fetched\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")
    assert {:error, :attachment_unavailable} = IMAP.fetch_part(client, 7, "2", 100)
    IMAP.close(client)
  end

  test "uses verified TLS, EXAMINE, UID search and BODY.PEEK, with bounded literal reads" do
    raw = "test\r\nbody"

    Process.put(
      :script,
      opening() ++
        [
          {"UID SEARCH UID 1:7 SINCE 1-Jan-2026", ["* SEARCH 2 4 7\r\n", "C OK search\r\n"]},
          {"UID FETCH 2 (UID RFC822.SIZE INTERNALDATE)",
           [
             "* 1 FETCH (UID 2 RFC822.SIZE #{byte_size(raw)} INTERNALDATE \"02-Dec-2026 12:00:00 +0000\")\r\n",
             "C OK metadata\r\n"
           ]},
          {"UID FETCH 2 (UID BODY.PEEK[]<0.101>)",
           ["* 1 FETCH (UID 2 BODY[]<0> {#{byte_size(raw)}}\r\n", raw, ")\r\n", "C OK body\r\n"]},
          {"UID FETCH 4 (UID RFC822.SIZE INTERNALDATE)",
           ["* 2 FETCH (UID 4 RFC822.SIZE 500)\r\n", "C OK metadata\r\n"]},
          {"UID FETCH 4 (UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)]<0.16384>)",
           [
             "* 2 FETCH (UID 4 BODY[HEADER.FIELDS (FROM SUBJECT)]<0> {48}\r\n",
             "From: school@example.com\r\nSubject: Too large\r\n\r\n",
             ")\r\n",
             "C OK headers\r\n"
           ]}
        ]
    )

    assert {:ok, client} = IMAP.open(opts(), "Sent Items")
    assert client.uid_validity == 42
    assert {:ok, batch} = IMAP.fetch_batch(client, 0, ~D[2026-01-01], 2, 100)
    assert batch.through == 4
    assert batch.more

    assert [
             %{uid: 2, raw: ^raw, internal_date: %DateTime{}},
             %{
               uid: 4,
               error: "message_too_large",
               error_sender: "school@example.com",
               error_subject: "Too large"
             }
           ] = batch.entries

    IMAP.close(client)
    assert Process.get(:closed)
    assert Process.get(:script) == []
  end

  test "empty UID windows advance the cursor without fetching messages" do
    Process.put(
      :script,
      opening(1200) ++
        [
          {"UID SEARCH UID 1:500 SINCE 1-Jan-2026", ["* SEARCH\r\n", "C OK search\r\n"]},
          {"UID SEARCH UID 501:1000 SINCE 1-Jan-2026", ["* SEARCH\r\n", "C OK search\r\n"]},
          {"UID SEARCH UID 1001:1199 SINCE 1-Jan-2026", ["* SEARCH\r\n", "C OK search\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:ok, %{entries: [], through: 1199, more: false}} =
             IMAP.fetch_batch(client, 0, ~D[2026-01-01], 20, 100)

    assert Process.get(:script) == []
  end

  test "sparse history search has a fixed window budget" do
    searches =
      for n <- 0..19 do
        {"UID SEARCH UID #{n * 500 + 1}:#{(n + 1) * 500} SINCE 1-Jan-2026",
         ["* SEARCH\r\n", "C OK search\r\n"]}
      end

    Process.put(:script, opening(50000) ++ searches)
    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:ok, %{entries: [], through: 10000, more: true}} =
             IMAP.fetch_batch(client, 0, ~D[2026-01-01], 20, 100)

    assert Process.get(:script) == []
  end

  test "unexpected literals are refused before their data is read" do
    Process.put(
      :script,
      opening() ++
        [
          {"UID FETCH 2 (UID RFC822.SIZE INTERNALDATE)",
           ["* 1 FETCH (RFC822.SIZE 10)\r\n", "C OK metadata\r\n"]},
          {"UID FETCH 2 (UID BODY.PEEK[]<0.101>)", ["* 1 FETCH (BODY[] {2000000000}\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")
    assert {:error, :imap_literal_too_large} = IMAP.fetch(client, 2, 100)
  end

  test "vanished messages and empty literals do not block later UID progress" do
    Process.put(
      :script,
      opening() ++
        [
          {"UID FETCH 2 (UID RFC822.SIZE INTERNALDATE)", ["C OK gone\r\n"]},
          {"UID FETCH 3 (UID RFC822.SIZE INTERNALDATE)",
           ["* 1 FETCH (RFC822.SIZE 0)\r\n", "C OK metadata\r\n"]},
          {"UID FETCH 3 (UID BODY.PEEK[]<0.101>)",
           ["* 1 FETCH (BODY[] {0}\r\n", ")\r\n", "C OK body\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")
    assert {:ok, %{uid: 2, error: "message_unavailable"}} = IMAP.fetch(client, 2, 100)
    assert {:ok, %{uid: 3, raw: ""}} = IMAP.fetch(client, 3, 100)
    assert Process.get(:script) == []
  end

  defp delete_target, do: %{"folder" => "Sent Items", "uid_validity" => 42, "uid" => 3}

  defp deletion_opening(capabilities \\ "IMAP4rev1 UIDPLUS") do
    opening() ++
      [
        {"CAPABILITY", ["* CAPABILITY #{capabilities}\r\n", "C OK capabilities\r\n"]},
        {"SELECT \"Sent Items\"", ["* OK [UIDVALIDITY 42]\r\n", "C OK [READ-WRITE] selected\r\n"]}
      ]
  end

  defp deletion_body(raw) do
    [
      {"UID SEARCH UID 3", ["* SEARCH 3\r\n", "C OK search\r\n"]},
      {"UID FETCH 3 (UID RFC822.SIZE INTERNALDATE)",
       ["* 1 FETCH (UID 3 RFC822.SIZE #{byte_size(raw)})\r\n", "C OK metadata\r\n"]},
      {"UID FETCH 3 (UID BODY.PEEK[]<0.23000001>)",
       ["* 1 FETCH (UID 3 BODY[] {#{byte_size(raw)}}\r\n", raw, ")\r\n", "C OK body\r\n"]}
    ]
  end

  defp deletion_raw,
    do:
      "From: spam@example.org\r\nDate: Thu, 03 Dec 2026 10:00:00 +0000\r\nMessage-ID: <delete-test@spam.org>\r\nSubject: Spam\r\n\r\nDelete only this message\r\n"

  test "deletion verifies fingerprint and expunges only the requested UID" do
    raw = deletion_raw()
    {:ok, attrs} = CozyCheckout.Correspondence.MIME.decode(raw, "incoming", nil)

    Process.put(
      :script,
      deletion_opening() ++
        deletion_body(raw) ++
        [
          {"UID STORE 3 +FLAGS.SILENT (\\Deleted)", ["C OK flags\r\n"]},
          {"UID EXPUNGE 3", ["* 1 EXPUNGE\r\n", "C OK deleted\r\n"]},
          {"UID SEARCH UID 3", ["* SEARCH\r\n", "C OK absent\r\n"]}
        ]
    )

    assert :ok = IMAP.delete_message(opts(), delete_target(), attrs.content_fingerprint)
    assert Process.get(:script) == []
  end

  test "absent UID is an idempotent success, without STORE or EXPUNGE" do
    Process.put(
      :script,
      deletion_opening() ++ [{"UID SEARCH UID 3", ["* SEARCH\r\n", "C OK absent\r\n"]}]
    )

    assert :ok = IMAP.delete_message(opts(), delete_target(), "fingerprint")
    assert Process.get(:script) == []
  end

  test "already deleted mail succeeds even if targeted expunge is unsupported" do
    Process.put(
      :script,
      deletion_opening("IMAP4rev1") ++
        [{"UID SEARCH UID 3", ["* SEARCH\r\n", "C OK absent\r\n"]}]
    )

    assert :ok = IMAP.delete_message(opts(), delete_target(), "fingerprint")
    assert Process.get(:script) == []
  end

  test "mail deleted by another client during either fetch is confirmed without mutation" do
    for stage <- [:metadata, :body] do
      fetch_script =
        case stage do
          :metadata ->
            [
              {"UID SEARCH UID 3", ["* SEARCH 3\r\n", "C OK present\r\n"]},
              {"UID FETCH 3 (UID RFC822.SIZE INTERNALDATE)", ["C OK gone\r\n"]}
            ]

          :body ->
            Enum.drop(deletion_body(deletion_raw()), -1) ++
              [{"UID FETCH 3 (UID BODY.PEEK[]<0.23000001>)", ["C OK gone\r\n"]}]
        end

      Process.put(
        :script,
        deletion_opening() ++
          fetch_script ++
          [{"UID SEARCH UID 3", ["* SEARCH\r\n", "C OK absent\r\n"]}]
      )

      assert :ok = IMAP.delete_message(opts(), delete_target(), "fingerprint")
      assert Process.get(:script) == []
    end
  end

  test "an unavailable body is not proof of deletion when the UID remains or search fails" do
    for replies <- [
          ["* SEARCH 3\r\n", "C OK present\r\n"],
          ["C OK missing search result\r\n"],
          ["C NO search failed\r\n"]
        ] do
      Process.put(
        :script,
        deletion_opening() ++
          [
            {"UID SEARCH UID 3", ["* SEARCH 3\r\n", "C OK present\r\n"]},
            {"UID FETCH 3 (UID RFC822.SIZE INTERNALDATE)", ["C OK unavailable\r\n"]},
            {"UID SEARCH UID 3", replies}
          ]
      )

      assert {:error, :delete_unverified} =
               IMAP.delete_message(opts(), delete_target(), "fingerprint")

      assert Process.get(:script) == []
    end
  end

  test "unsupported UIDPLUS and changed UIDVALIDITY do not mutate the mailbox" do
    Process.put(:script, opening())

    assert {:error, :delete_uid_validity_changed} =
             IMAP.delete_message(
               opts(),
               Map.put(delete_target(), "uid_validity", 41),
               "fingerprint"
             )

    assert Process.get(:script) == []

    Process.put(
      :script,
      deletion_opening("IMAP4rev1") ++
        [{"UID SEARCH UID 3", ["* SEARCH 3\r\n", "C OK present\r\n"]}]
    )

    assert {:error, :delete_unsupported} =
             IMAP.delete_message(opts(), delete_target(), "fingerprint")

    assert Process.get(:script) == []

    Process.put(
      :script,
      opening() ++
        [
          {"CAPABILITY", ["* CAPABILITY UIDPLUS\r\n", "C OK\r\n"]},
          {"SELECT \"Sent Items\"", ["* OK [UIDVALIDITY 43]\r\n", "C OK selected\r\n"]}
        ]
    )

    assert {:error, :delete_uid_validity_changed} =
             IMAP.delete_message(opts(), delete_target(), "fingerprint")

    assert Process.get(:script) == []
  end

  test "same UID and Message-ID with changed content cannot be deleted" do
    Process.put(:script, deletion_opening() ++ deletion_body(deletion_raw()))

    assert {:error, :delete_content_mismatch} =
             IMAP.delete_message(opts(), delete_target(), "different-fingerprint")

    assert Process.get(:script) == []
  end

  test "lost deletion confirmation can be verified without another mutation" do
    raw = deletion_raw()
    {:ok, attrs} = CozyCheckout.Correspondence.MIME.decode(raw, "incoming", nil)

    Process.put(
      :script,
      deletion_opening() ++
        deletion_body(raw) ++
        [
          {"UID STORE 3 +FLAGS.SILENT (\\Deleted)", ["C OK flags\r\n"]},
          {"UID EXPUNGE 3", [{:error, :timeout}]}
        ]
    )

    assert {:error, :delete_unverified} =
             IMAP.delete_message(opts(), delete_target(), attrs.content_fingerprint)

    Process.put(
      :script,
      deletion_opening() ++ [{"UID SEARCH UID 3", ["* SEARCH\r\n", "C OK absent\r\n"]}]
    )

    assert :ok = IMAP.delete_message(opts(), delete_target(), attrs.content_fingerprint)
    assert Process.get(:script) == []
  end

  test "sent APPEND uses a synchronizing byte literal, Seen, INTERNALDATE and APPENDUID" do
    raw = "Subject: Příjezd\r\n\r\nČeský text\r\n"

    Process.put(
      :script,
      opening() ++
        [
          {"APPEND \"Sent Items\" (\\Seen) \"03-Dec-2026 10:11:12 +0000\" {#{byte_size(raw)}}",
           ["+ Ready for literal\r\n"]},
          {{:wire, raw <> "\r\n"}, ["* 8 EXISTS\r\n", "C OK [APPENDUID 42 8] appended\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:ok, %{uid_validity: 42, uid: 8}} =
             IMAP.append_sent(client, "Sent Items", raw, ~U[2026-12-03 10:11:12Z])

    assert Process.get(:script) == []
  end

  test "APPEND without UIDPLUS still records confirmed success" do
    Process.put(
      :script,
      opening() ++
        [
          {"APPEND \"Sent Items\" (\\Seen) \"03-Dec-2026 10:11:12 +0000\" {4}", ["+ go\r\n"]},
          {{:wire, "body\r\n"}, ["C OK appended\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:ok, %{uid_validity: nil, uid: nil}} =
             IMAP.append_sent(client, "Sent Items", "body", ~U[2026-12-03 10:11:12Z])
  end

  test "APPEND refusal before continuation never sends body, lost completion stays uncertain" do
    header = "APPEND \"Sent Items\" (\\Seen) \"03-Dec-2026 10:11:12 +0000\" {4}"
    Process.put(:script, opening() ++ [{header, ["C NO [OVERQUOTA] private response\r\n"]}])
    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:error, :sent_copy_append_rejected} =
             IMAP.append_sent(client, "Sent Items", "body", ~U[2026-12-03 10:11:12Z])

    assert Process.get(:script) == []

    Process.put(
      :script,
      opening() ++ [{header, ["+ go\r\n"]}, {{:wire, "body\r\n"}, [{:error, :closed}]}]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:unknown, :sent_copy_append_unknown} =
             IMAP.append_sent(client, "Sent Items", "body", ~U[2026-12-03 10:11:12Z])
  end

  test "sent-copy SEARCH verifies Message-ID and fingerprint using bounded BODY.PEEK" do
    raw =
      "From: house@example.org\r\nTo: school@example.org\r\nDate: Thu, 03 Dec 2026 10:11:12 +0000\r\nMessage-ID: <copy@example.org>\r\nSubject: Copy\r\n\r\nBody"

    {:ok, attrs} = CozyCheckout.Correspondence.MIME.decode(raw, "outgoing", nil)

    Process.put(
      :script,
      opening() ++
        [
          {"UID SEARCH HEADER Message-ID \"<copy@example.org>\"",
           ["* SEARCH 7\r\n", "C OK search\r\n"]},
          {"UID FETCH 7 (UID RFC822.SIZE INTERNALDATE)",
           ["* 1 FETCH (UID 7 RFC822.SIZE #{byte_size(raw)})\r\n", "C OK metadata\r\n"]},
          {"UID FETCH 7 (UID BODY.PEEK[]<0.23000001>)",
           ["* 1 FETCH (UID 7 BODY[] {#{byte_size(raw)}}\r\n", raw, ")\r\n", "C OK body\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")
    assert {:found, %{uid: 7, raw: ^raw}} = IMAP.find_sent_copy(client, attrs)
    assert Process.get(:script) == []
  end

  test "too many possible sent copies cannot be mistaken for absence" do
    Process.put(
      :script,
      opening() ++
        [
          {"UID SEARCH HEADER Message-ID \"<copy@example.org>\"",
           ["* SEARCH #{Enum.join(1..21, " ")}\r\n", "C OK search\r\n"]}
        ]
    )

    {:ok, client} = IMAP.open(opts(), "Sent Items")

    assert {:error, :sent_copy_search_limit} =
             IMAP.find_sent_copy(client, %{message_id_header: "<copy@example.org>"})

    assert Process.get(:script) == []
  end

  test "folder rejection is distinct from authentication failure" do
    [{login, replies} | _] = opening()

    Process.put(:script, [
      {login, replies},
      {"EXAMINE \"Sent Items\"", ["C NO missing-folder secret-looking response\r\n"]}
    ])

    assert {:error, :imap_examine_failed} = IMAP.open(opts(), "Sent Items")
    assert Process.get(:closed)
  end

  test "authentication failure closes socket without returning server response or credentials" do
    Process.put(:script, [
      {"LOGIN \"reader\" \"p\\\\\\\"ass\"", ["C NO secret-looking server response\r\n"]}
    ])

    assert {:error, :imap_login_failed} = IMAP.open(opts(), "Sent Items")
    assert Process.get(:closed)
  end
end
