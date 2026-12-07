defmodule CozyCheckout.Correspondence.IMAP do
  @moduledoc "Verified TLS IMAP: read-only import, explicit sent-copy APPEND and verified UID deletion."
  @timeout 15_000
  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  def open(opts, folder) do
    transport = Keyword.get(opts, :transport, :ssl)
    host = String.to_charlist(opts[:host])

    tls = [
      :binary,
      active: false,
      packet: :line,
      packet_size: 65_536,
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 10,
      server_name_indication: host,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    case transport.connect(host, opts[:port], tls, @timeout) do
      {:ok, socket} ->
        client = %{socket: socket, transport: transport}

        try do
          with {:ok, _} <- greeting(client),
               {:ok, _} <-
                 stage(
                   command(client, [
                     "LOGIN ",
                     quoted_string(opts[:username]),
                     " ",
                     quoted_string(opts[:password])
                   ]),
                   :imap_login_failed
                 ),
               {:ok, lines} <-
                 stage(command(client, ["EXAMINE ", quoted_string(folder)]), :imap_examine_failed),
               {:ok, validity} <- response_number(lines, "UIDVALIDITY"),
               {:ok, next_uid} <- response_number(lines, "UIDNEXT") do
            {:ok,
             Map.merge(client, %{uid_validity: validity, next_uid: next_uid, folder: folder})}
          else
            {:error, reason} ->
              close(client)
              {:error, reason}
          end
        rescue
          _ ->
            close(client)
            {:error, :imap_open_failed}
        end

      {:error, :nxdomain} ->
        {:error, :imap_dns_failed}

      {:error, :econnrefused} ->
        {:error, :imap_connection_refused}

      {:error, :timeout} ->
        {:error, :imap_connect_timeout}

      {:error, {:tls_alert, _}} ->
        {:error, :imap_tls_failed}

      _ ->
        {:error, :imap_connect_failed}
    end
  end

  # Managed objects require a writable, explicitly named folder and targeted expunge.
  def open_managed(opts, folder) do
    with {:ok, client} <- open(opts, folder) do
      result =
        with {:ok, lines} <- command(client, "CAPABILITY"),
             :ok <- managed_capabilities(lines),
             {:ok, selected} <-
               stage(
                 command(client, ["SELECT ", quoted_string(folder)]),
                 :managed_folder_select_failed
               ),
             {:ok, validity} <- response_number(selected, "UIDVALIDITY"),
             :ok <- managed_validity(validity, client.uid_validity),
             :ok <- managed_writable(selected) do
          {:ok, client}
        else
          {:error, _} = error -> error
          _ -> {:error, :managed_folder_unsupported}
        end

      case result do
        {:ok, _} ->
          result

        error ->
          close(client)
          error
      end
    end
  end

  defp managed_capabilities(lines) do
    if Enum.any?(
         lines,
         &(is_binary(&1) and Regex.match?(~r/^\* CAPABILITY .*(?:\bUIDPLUS\b|\bIMAP4REV2\b)/i, &1))
       ), do: :ok, else: {:error, :managed_folder_uidplus_required}
  end

  defp managed_validity(value, value), do: :ok
  defp managed_validity(_, _), do: {:error, :uid_validity_changed}

  defp managed_writable(lines) do
    if Enum.any?(lines, &(is_binary(&1) and String.contains?(String.upcase(&1), "[READ-WRITE]"))),
      do: :ok,
      else: {:error, :managed_folder_read_only}
  end

  def fetch_part(client, uid, part, max_bytes)
      when is_integer(uid) and uid > 0 and is_binary(part) and is_integer(max_bytes) and
             max_bytes > 0 do
    if Regex.match?(~r/\A[1-9]\d*(?:\.[1-9]\d*)*\z/, part) do
      with {:ok, lines} <-
             command(
               client,
               "UID FETCH #{uid} (UID BODY.PEEK[#{part}]<0.#{max_bytes + 1}>)",
               max_bytes + 1
             ),
           true <-
             Enum.any?(
               lines,
               &(is_binary(&1) and Regex.match?(Regex.compile!("\\bUID #{uid}\\b", "i"), &1))
             ),
           [bytes] <- for({:literal, bytes} <- lines, do: bytes),
           true <- byte_size(bytes) <= max_bytes do
        {:ok, bytes}
      else
        _ -> {:error, :attachment_unavailable}
      end
    else
      {:error, :attachment_unavailable}
    end
  end

  # RFC 4315: never use mailbox-wide EXPUNGE or CLOSE. A retry rechecks
  # UIDVALIDITY and the exact decoded fingerprint, and accepts an absent UID.
  def delete_message(opts, target, fingerprint) do
    with true <-
           is_integer(target["uid"]) and target["uid"] > 0 and is_integer(target["uid_validity"]) and
             target["uid_validity"] > 0,
         {:ok, client} <- open(opts, target["folder"]) do
      try do
        delete_selected(client, target, fingerprint)
      after
        close(client)
      end
    else
      false -> {:error, :delete_unverified}
      error -> error
    end
  end

  defp delete_selected(client, target, fingerprint) do
    uid = target["uid"]

    with :ok <- deletion_validity(client.uid_validity, target["uid_validity"]),
         {:ok, lines} <- command(client, "CAPABILITY"),
         supports_delete? =
           Enum.any?(
             lines,
             &(is_binary(&1) and
                 Regex.match?(~r/^\* CAPABILITY .*(?:\bUIDPLUS\b|\bIMAP4REV2\b)/i, &1))
           ),
         {:ok, selected} <- command(client, ["SELECT ", quoted_string(target["folder"])]),
         {:ok, validity} <- response_number(selected, "UIDVALIDITY"),
         :ok <- deletion_validity(validity, target["uid_validity"]) do
      case command(client, "UID SEARCH UID #{uid}") do
        {:ok, lines} ->
          case search_uids(lines, 0, 4_294_967_295) do
            {:ok, []} ->
              :ok

            {:ok, [^uid]} ->
              if supports_delete?,
                do: delete_verified(client, uid, fingerprint),
                else: {:error, :delete_unsupported}

            _ ->
              {:error, :delete_unverified}
          end

        _ ->
          {:error, :delete_unverified}
      end
    else
      {:error, :delete_uid_validity_changed} = error -> error
      _ -> {:error, :delete_unverified}
    end
  end

  defp deletion_validity(value, expected) do
    if value == expected, do: :ok, else: {:error, :delete_uid_validity_changed}
  end

  defp delete_verified(client, uid, fingerprint) do
    with {:ok, %{raw: raw, internal_date: date}} <- fetch(client, uid, 23_000_000),
         {:ok, attrs} <- CozyCheckout.Correspondence.MIME.decode(raw, "incoming", date),
         true <- attrs.content_fingerprint == fingerprint,
         {:ok, _} <- command(client, "UID STORE #{uid} +FLAGS.SILENT (\\Deleted)"),
         {:ok, _} <- command(client, "UID EXPUNGE #{uid}"),
         {:ok, lines} <- command(client, "UID SEARCH UID #{uid}"),
         {:ok, []} <- search_uids(lines, 0, 4_294_967_295) do
      :ok
    else
      # Another client may expunge the UID after SEARCH, or between the metadata
      # and body fetch. Only a fresh, successful SEARCH can confirm it is gone.
      {:ok, %{error: "message_unavailable"}} -> confirm_deleted(client, uid)
      false -> {:error, :delete_content_mismatch}
      _ -> {:error, :delete_unverified}
    end
  end

  defp confirm_deleted(client, uid) do
    with {:ok, lines} <- command(client, "UID SEARCH UID #{uid}"),
         {:ok, []} <- search_uids(lines, 0, 4_294_967_295) do
      :ok
    else
      _ -> {:error, :delete_unverified}
    end
  end

  defp greeting(client) do
    case client.transport.recv(client.socket, 0, @timeout) do
      {:ok, line} ->
        if String.starts_with?(line, "* OK"),
          do: {:ok, :ready},
          else: {:error, :imap_greeting_failed}

      _ ->
        {:error, :imap_greeting_failed}
    end
  end

  defp stage({:ok, _} = result, _category), do: result
  defp stage({:error, _}, category), do: {:error, category}

  def close(client), do: client.transport.close(client.socket)

  def fetch_batch(client, last_uid, since, limit, max_bytes) do
    date = "#{since.day}-#{Enum.at(@months, since.month - 1)}-#{since.year}"

    with {:ok, uids, upper} <- search_windows(client, last_uid, date, 20) do
      selected = Enum.take(uids, limit)

      entries =
        Enum.reduce_while(selected, {:ok, []}, fn uid, {:ok, acc} ->
          case fetch(client, uid, max_bytes) do
            {:ok, entry} -> {:cont, {:ok, [entry | acc]}}
            {:error, reason} -> {:halt, {:error, reason}}
          end
        end)

      case entries do
        {:ok, entries} ->
          through = if length(uids) > limit, do: List.last(selected), else: upper

          {:ok,
           %{
             entries: Enum.reverse(entries),
             through: through,
             more: through < client.next_uid - 1
           }}

        error ->
          error
      end
    end
  end

  # UID ranges are not message counts. Old/deleted mail can leave huge empty ranges.
  # Skip up to 20 empty windows per job without fetching any excluded message bodies.
  defp search_windows(client, last_uid, date, remaining) do
    upper = min(last_uid + 500, client.next_uid - 1)

    if upper <= last_uid do
      {:ok, [], last_uid}
    else
      with {:ok, lines} <-
             command(client, "UID SEARCH UID #{last_uid + 1}:#{upper} SINCE #{date}"),
           {:ok, uids} <- search_uids(lines, last_uid, upper) do
        if uids == [] and remaining > 1 and upper < client.next_uid - 1,
          do: search_windows(client, upper, date, remaining - 1),
          else: {:ok, uids, upper}
      end
    end
  end

  def fetch(client, uid, max_bytes) when is_integer(uid) and uid > 0 do
    with {:ok, lines} <- command(client, "UID FETCH #{uid} (UID RFC822.SIZE INTERNALDATE)"),
         {:ok, size} <- fetch_size(lines) do
      if size > max_bytes do
        {:ok, Map.merge(%{uid: uid, error: "message_too_large"}, error_headers(client, uid))}
      else
        with {:ok, body_lines} <-
               command(
                 client,
                 "UID FETCH #{uid} (UID BODY.PEEK[]<0.#{max_bytes + 1}>)",
                 max_bytes + 1
               ),
             [raw] <- for({:literal, raw} <- body_lines, do: raw),
             true <- byte_size(raw) <= max_bytes do
          date = lines |> Enum.filter(&is_binary/1) |> Enum.join(" ")

          internal =
            case Regex.run(~r/INTERNALDATE "([^"]+)"/i, date) do
              [_, value] ->
                value
                |> String.replace(~r/^(\d+)-(\w+)-(\d+)/, "\\1 \\2 \\3")
                |> Mail.Parsers.RFC2822.to_datetime()

              _ ->
                nil
            end

          {:ok, %{uid: uid, raw: raw, internal_date: internal}}
        else
          {:error, _} = error -> error
          _ -> {:ok, %{uid: uid, error: "message_unavailable"}}
        end
      end
    else
      {:error, :imap_missing_message} -> {:ok, %{uid: uid, error: "message_unavailable"}}
      error -> error
    end
  end

  # Used only by the sent-copy worker. A SEARCH substring is never enough to
  # deduplicate: fetch bounded candidates with BODY.PEEK and verify the source fingerprint.
  def find_sent_copy(client, outgoing) do
    with {:ok, lines} <-
           command(client, [
             "UID SEARCH HEADER Message-ID ",
             quoted_string(outgoing.message_id_header)
           ]),
         {:ok, uids} <- search_uids(lines, 0, 4_294_967_295),
         true <- length(uids) <= 20 do
      Enum.reduce_while(uids, :absent, fn uid, status ->
        case fetch(client, uid, 23_000_000) do
          {:ok, %{raw: raw} = entry} ->
            case CozyCheckout.Correspondence.MIME.decode(raw, "outgoing", entry.internal_date) do
              {:ok, attrs} ->
                cond do
                  attrs.message_id_header == outgoing.message_id_header and
                      attrs.content_fingerprint == outgoing.content_fingerprint ->
                    {:halt, {:found, entry}}

                  attrs.normalized_message_id ==
                      CozyCheckout.Correspondence.ThreadHeaders.message_id(
                        outgoing.message_id_header
                      ) ->
                    {:cont, {:error, :sent_copy_conflict}}

                  true ->
                    {:cont, status}
                end

              _ ->
                {:cont, {:error, :sent_copy_unverifiable}}
            end

          _ ->
            {:cont, {:error, :sent_copy_unverifiable}}
        end
      end)
    else
      false -> {:error, :sent_copy_search_limit}
      {:error, _} -> {:error, :sent_copy_search_failed}
    end
  end

  # RFC 9051 §6.3.12: a synchronizing literal; only transmit bytes after '+'.
  # The exact frozen MIME is filed with Seen and a stable INTERNALDATE. No CREATE,
  # STORE, EXPUNGE, sender/recipient change or SMTP operation is involved.
  def append_sent(client, folder, raw, date) when byte_size(raw) <= 23_000_000 do
    if folder != client.folder, do: raise(ArgumentError, "unexpected sent folder")

    date =
      "#{String.pad_leading(to_string(date.day), 2, "0")}-#{Enum.at(@months, date.month - 1)}-#{date.year} " <>
        Calendar.strftime(date, "%H:%M:%S +0000")

    header = [
      "C APPEND ",
      quoted_string(folder),
      " (\\Seen) ",
      quoted_string(date),
      " {",
      to_string(byte_size(raw)),
      "}\r\n"
    ]

    with :ok <- client.transport.send(client.socket, header),
         :continue <- append_response(client, :continuation, 0) do
      case client.transport.send(client.socket, [raw, "\r\n"]) do
        :ok -> append_response(client, :completion, 0)
        _ -> {:unknown, :sent_copy_append_unknown}
      end
    else
      _ -> {:error, :sent_copy_append_rejected}
    end
  end

  defp append_response(_client, phase, bytes) when bytes > 65_536,
    do: append_io_error(phase)

  defp append_response(client, phase, bytes) do
    case client.transport.recv(client.socket, 0, @timeout) do
      {:ok, line} ->
        cond do
          phase == :continuation and String.starts_with?(line, "+") ->
            :continue

          phase == :completion and Regex.match?(~r/^C OK(?:[ \r\n]|$)/, line) ->
            receipt =
              case Regex.run(~r/\[APPENDUID ([1-9]\d*) ([1-9]\d*)\]/i, line) do
                [_, validity, uid] ->
                  %{uid_validity: String.to_integer(validity), uid: String.to_integer(uid)}

                _ ->
                  %{uid_validity: nil, uid: nil}
              end

            {:ok, receipt}

          Regex.match?(~r/^C (?:NO|BAD)(?:[ \r\n]|$)/, line) ->
            {:error, :sent_copy_append_rejected}

          String.starts_with?(line, ["C ", "* BYE", "+"]) ->
            append_io_error(phase)

          true ->
            append_response(client, phase, bytes + byte_size(line))
        end

      _ ->
        append_io_error(phase)
    end
  end

  defp append_io_error(:continuation), do: {:error, :sent_copy_append_rejected}
  defp append_io_error(:completion), do: {:unknown, :sent_copy_append_unknown}

  defp error_headers(client, uid) do
    # A rejected oversized body still has useful small headers. No Seen mutation.
    case command(
           client,
           "UID FETCH #{uid} (UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)]<0.16384>)",
           16_384
         ) do
      {:ok, lines} ->
        case for({:literal, raw} <- lines, do: raw) do
          [raw] -> CozyCheckout.Correspondence.MIME.error_headers(raw)
          _ -> %{}
        end

      _ ->
        %{}
    end
  end

  defp fetch_size(lines) do
    case Regex.run(~r/RFC822.SIZE (\d+)/i, Enum.join(lines, " ")) do
      [_, size] -> {:ok, String.to_integer(size)}
      _ -> {:error, :imap_missing_message}
    end
  end

  defp search_uids(lines, lower, upper) do
    line = Enum.find(lines, &String.starts_with?(&1, "* SEARCH"))

    if line do
      uids =
        line |> String.trim() |> String.split() |> Enum.drop(2) |> Enum.map(&String.to_integer/1)

      {:ok, uids |> Enum.filter(&(&1 > lower and &1 <= upper)) |> Enum.uniq() |> Enum.sort()}
    else
      {:error, :imap_invalid_search}
    end
  rescue
    _ -> {:error, :imap_invalid_search}
  end

  defp response_number(lines, key) do
    case Regex.run(Regex.compile!("\\[#{key} (\\d+)\\]", "i"), Enum.join(lines, " ")) do
      [_, value] -> {:ok, String.to_integer(value)}
      _ -> {:error, :imap_invalid_mailbox}
    end
  end

  # Commands are sequential; fixed tag never contains user data. Server responses are never logged.
  defp command(client, payload, literal_limit \\ 0) do
    with :ok <- client.transport.send(client.socket, ["C ", payload, "\r\n"]) do
      receive_response(client, literal_limit, [], 0)
    else
      _ -> {:error, :imap_io_failed}
    end
  end

  defp receive_response(_client, _limit, _acc, count) when count > 65_536,
    do: {:error, :imap_response_too_large}

  defp receive_response(client, limit, acc, count) do
    case client.transport.recv(client.socket, 0, @timeout) do
      {:ok, line} ->
        cond do
          String.starts_with?(line, "C OK") ->
            {:ok, Enum.reverse([line | acc])}

          String.starts_with?(line, "C ") or String.starts_with?(line, "* BYE") ->
            {:error, :imap_command_failed}

          true ->
            case Regex.run(~r/\{(\d+)\}\r\n$/, line) do
              [_, size] ->
                size = String.to_integer(size)

                cond do
                  size == 0 and limit > 0 ->
                    receive_response(
                      client,
                      0,
                      [{:literal, ""}, line | acc],
                      count + byte_size(line)
                    )

                  size > 0 and size <= limit ->
                    with :ok <- client.transport.setopts(client.socket, packet: :raw),
                         {:ok, literal} <- client.transport.recv(client.socket, size, @timeout),
                         :ok <- client.transport.setopts(client.socket, packet: :line) do
                      receive_response(
                        client,
                        0,
                        [{:literal, literal}, line | acc],
                        count + byte_size(line)
                      )
                    else
                      _ -> {:error, :imap_io_failed}
                    end

                  true ->
                    {:error, :imap_literal_too_large}
                end

              _ ->
                receive_response(client, limit, [line | acc], count + byte_size(line))
            end
        end

      _ ->
        {:error, :imap_io_failed}
    end
  end

  defp quoted_string(value) do
    if String.contains?(value, ["\r", "\n", <<0>>]),
      do: raise(ArgumentError, "invalid IMAP string")

    ["\"", value |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\""), "\""]
  end
end
