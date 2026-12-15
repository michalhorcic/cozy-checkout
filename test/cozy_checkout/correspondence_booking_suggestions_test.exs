defmodule CozyCheckout.Correspondence.BookingSuggestionsTest do
  use CozyCheckout.DataCase, async: false
  alias CozyCheckout.{Correspondence, Repo}
  alias CozyCheckout.Correspondence.{BookingCreations, BookingSuggestions, Message}

  setup do
    previous = Application.get_env(:cozy_checkout, :mailbox_reply_ai)
    defaults = Req.default_options()

    Application.put_env(:cozy_checkout, :mailbox_reply_ai,
      enabled: true,
      api_key: "test",
      model: "shared-model"
    )

    Req.default_options(plug: {Req.Test, __MODULE__})
    Req.Test.verify_on_exit!()

    on_exit(fn ->
      Req.default_options(defaults)

      if previous,
        do: Application.put_env(:cozy_checkout, :mailbox_reply_ai, previous),
        else: Application.delete_env(:cozy_checkout, :mailbox_reply_ai)
    end)

    {:ok, message} =
      Correspondence.create_message(%{
        direction: "incoming",
        sent_at: ~U[2026-12-03 12:00:00.000000Z],
        sender: %{"name" => "Škola", "address" => "school@example.org"},
        recipients: [],
        subject: "Pobyt",
        text_body: "Celkem 20 osob." <> String.duplicate("á", 5000)
      })

    {:ok, origin} = BookingCreations.open(BookingCreations.token("message", message.id, :all))
    %{message: message, origin: origin, form: %{"notes" => "Ruční poznámka"}}
  end

  defp suggestion(context, uncertain \\ false) do
    {:ok, snapshot} =
      BookingSuggestions.prepare(context.origin, [context.message.id], context.form)

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      [source] = Jason.decode!(Jason.decode!(raw)["input"])["messages"]
      assert String.length(source["text"]) == 4000
      assert source["id"] == context.message.id
      refute Map.has_key?(source, "updated_at")
      refute Map.has_key?(source, "html_body")
      refute Map.has_key?(source, "attachments")

      Req.Test.json(conn, %{
        "status" => "completed",
        "output" => [
          %{
            "type" => "message",
            "content" => [
              %{
                "type" => "output_text",
                "text" =>
                  Jason.encode!(%{
                    fields: [
                      %{
                        field: "unclassified_guests",
                        value: "20",
                        source_id: context.message.id,
                        quote: "Celkem 20 osob.",
                        uncertain: uncertain
                      }
                    ],
                    warnings: []
                  })
              }
            ]
          }
        ]
      })
    end)

    {:ok, suggestion} = BookingSuggestions.generate(snapshot)
    suggestion
  end

  defp adopt(
         context,
         suggestion,
         fields \\ ["unclassified_guests"],
         edits \\ %{"unclassified_guests" => "21"}
       ) do
    BookingSuggestions.adopt(
      suggestion,
      context.origin,
      [context.message.id],
      context.form,
      fields,
      edits
    )
  end

  test "adoption returns only explicitly selected editable values and writes no business records",
       context do
    suggestion = suggestion(context)
    assert BookingSuggestions.current_sources?(suggestion)
    assert {:ok, %{"unclassified_guests" => "21"}} = adopt(context, suggestion)
    assert {:error, _} = adopt(context, suggestion, [])
    assert {:error, _} = adopt(context, suggestion, ["status"], %{"status" => "active"})

    assert {:error, _} =
             adopt(context, suggestion, ["unclassified_guests"], %{"unclassified_guests" => "-1"})

    assert Repo.aggregate(CozyCheckout.Bookings.Booking, :count) == 0
    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 0
    assert Repo.aggregate(CozyCheckout.Correspondence.Assignment, :count) == 0
  end

  test "uncertain values require manual resolution", context do
    assert {:error, _} = adopt(context, suggestion(context, true))
  end

  test "form, origin and selected-source changes reject stale proposals", context do
    suggestion = suggestion(context)

    assert {:error, _} =
             adopt(%{context | form: %{"notes" => "Changed during generation"}}, suggestion)

    assert {:error, _} =
             adopt(%{context | origin: Map.put(context.origin, :scope, nil)}, suggestion)

    assert {:error, _} =
             BookingSuggestions.adopt(
               suggestion,
               context.origin,
               [],
               context.form,
               ["unclassified_guests"],
               %{"unclassified_guests" => "20"}
             )
  end

  test "changed, newly assigned, irrelevant and deleted sources cannot be adopted", context do
    suggestion = suggestion(context)
    Repo.update!(Ecto.Changeset.change(context.message, text_body: "Changed"))
    refute BookingSuggestions.current_sources?(suggestion)
    assert {:error, _} = adopt(context, suggestion)

    Repo.update!(
      Ecto.Changeset.change(Repo.get!(Message, context.message.id),
        text_body: context.message.text_body
      )
    )

    suggestion = suggestion(context)
    guest = Repo.insert!(%CozyCheckout.Guests.Guest{name: "Existing"})

    booking =
      Repo.insert!(%CozyCheckout.Bookings.Booking{
        guest_id: guest.id,
        check_in_date: ~D[2027-01-11]
      })

    Correspondence.assign_message(context.message.id, booking.id)
    assert {:error, _} = adopt(context, suggestion)
    Correspondence.assign_message(context.message.id, nil)
    Correspondence.mark_irrelevant(context.message.id)
    assert {:error, _} = adopt(context, suggestion)
    Repo.delete!(Repo.get!(Message, context.message.id))
    refute BookingSuggestions.current_sources?(suggestion)
    assert {:error, _} = adopt(context, suggestion)
  end

  test "invalid and excessive selection is rejected before API access", context do
    assert {:error, _} = BookingSuggestions.prepare(context.origin, [], context.form)
    assert {:error, _} = BookingSuggestions.prepare(context.origin, ["invalid"], context.form)

    assert {:error, _} =
             BookingSuggestions.prepare(
               context.origin,
               List.duplicate(context.message.id, 9),
               context.form
             )

    assert {:error, _} =
             BookingSuggestions.prepare(context.origin, [Ecto.UUID.generate()], context.form)
  end
end
