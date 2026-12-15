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

  defp fill(context, suggestion, guest_id \\ nil) do
    BookingSuggestions.fill(
      suggestion,
      context.origin,
      [context.message.id],
      context.form,
      guest_id
    )
  end

  test "fills all certain values and creates the guest immediately; repeats reuse that guest",
       context do
    suggestion = suggestion(context)
    assert {:ok, result} = fill(context, suggestion)
    assert result.values == %{"unclassified_guests" => "20"}
    assert result.guest_created
    assert Repo.get!(CozyCheckout.Guests.Guest, result.guest.id).email == "school@example.org"
    assert {:ok, again} = fill(context, suggestion)
    assert again.guest.id == result.guest.id
    refute again.guest_created
    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 1
    assert Repo.aggregate(CozyCheckout.Bookings.Booking, :count) == 0
    assert Repo.aggregate(CozyCheckout.Correspondence.Assignment, :count) == 0
  end

  test "uncertain values stay out of the form and are flagged for completion", context do
    assert {:ok, result} = fill(context, suggestion(context, true))
    assert result.values == %{}
    assert result.attention == ["unclassified_guests"]
  end

  test "exact and manually linked email reuse an existing guest without changing it", context do
    guest =
      Repo.insert!(%CozyCheckout.Guests.Guest{
        name: "Existing",
        email: "PRIMARY@school.org",
        phone: "123"
      })

    Correspondence.Contacts.link("school@example.org", guest.id)
    assert {:ok, result} = fill(context, suggestion(context))
    assert result.guest.id == guest.id
    refute result.guest_created
    assert Repo.get!(CozyCheckout.Guests.Guest, guest.id) == guest
    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 1
  end

  test "manual guest selection is preserved and domain alone does not match", context do
    guest = Repo.insert!(%CozyCheckout.Guests.Guest{name: "Manual", email: "other@example.org"})
    suggestion = suggestion(context)
    assert {:ok, result} = fill(context, suggestion, guest.id)
    assert result.guest.id == guest.id
    assert {:ok, automatic} = fill(context, suggestion)
    assert automatic.guest.id != guest.id
    assert automatic.guest_created
  end

  test "ambiguous or uncertain contact requires manual selection without creating a guest",
       context do
    primary =
      Repo.insert!(%CozyCheckout.Guests.Guest{name: "Primary", email: "school@example.org"})

    other = Repo.insert!(%CozyCheckout.Guests.Guest{name: "Other", email: "other@example.org"})
    Correspondence.Contacts.link("school@example.org", other.id)
    suggestion = suggestion(context)
    assert {:ok, result} = fill(context, suggestion)
    assert result.guest == nil
    assert result.values["unclassified_guests"] == "20"
    assert result.warnings != []
    assert Repo.get!(CozyCheckout.Guests.Guest, primary.id) == primary

    uncertain_email = %{
      "field" => "email",
      "value" => "school@example.org",
      "source_id" => context.message.id,
      "quote" => "school@example.org",
      "uncertain" => true
    }

    assert {:ok, uncertain} = fill(context, %{suggestion | fields: [uncertain_email]})
    assert uncertain.guest == nil
    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 2
  end

  test "form, origin and selected-source changes reject stale results before guest creation",
       context do
    suggestion = suggestion(context)

    assert {:error, _} =
             fill(%{context | form: %{"notes" => "Changed during generation"}}, suggestion)

    assert {:error, _} =
             fill(%{context | origin: Map.put(context.origin, :scope, nil)}, suggestion)

    assert {:error, _} = BookingSuggestions.fill(suggestion, context.origin, [], context.form)
    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 0
  end

  test "changed, newly assigned, irrelevant and deleted sources block filling and guest creation",
       context do
    suggestion = suggestion(context)
    Repo.update!(Ecto.Changeset.change(context.message, text_body: "Changed"))
    assert {:error, _} = fill(context, suggestion)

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
    assert {:error, _} = fill(context, suggestion)
    Correspondence.assign_message(context.message.id, nil)
    Correspondence.mark_irrelevant(context.message.id)
    assert {:error, _} = fill(context, suggestion)
    Repo.delete!(Repo.get!(Message, context.message.id))
    assert {:error, _} = fill(context, suggestion)
    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 1
  end

  test "concurrent results create one guest", context do
    suggestion = suggestion(context)
    tasks = for _ <- 1..2, do: Task.async(fn -> fill(context, suggestion) end)
    results = Task.await_many(tasks)
    assert Enum.all?(results, &match?({:ok, %{guest: %CozyCheckout.Guests.Guest{}}}, &1))

    assert results |> Enum.map(fn {:ok, result} -> result.guest.id end) |> Enum.uniq() |> length() ==
             1

    assert Repo.aggregate(CozyCheckout.Guests.Guest, :count) == 1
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
