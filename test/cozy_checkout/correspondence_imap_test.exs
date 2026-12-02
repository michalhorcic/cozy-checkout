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
      assert IO.iodata_to_binary(data) == "C " <> expected <> "\r\n"
      Process.put(:script, rest)
      Process.put(:responses, Process.get(:responses, []) ++ replies)
      :ok
    end

    def recv(:socket, size, 15_000) do
      [reply | rest] = Process.get(:responses)
      Process.put(:responses, rest)
      if size > 0, do: assert(byte_size(reply) == size)
      {:ok, reply}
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
