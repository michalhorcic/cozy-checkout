defmodule CozyCheckoutWeb.KitchenCostsLive.Index do
  use CozyCheckoutWeb, :live_view
  alias CozyCheckout.{KitchenCosts, Recipes}
  alias CozyCheckout.KitchenCosts.{PriceImports, UnitConversion}
  alias CozyCheckout.Recipes.Ingredient
  import CozyCheckoutWeb.KitchenCostsLive.Helpers
  import CozyCheckoutWeb.KitchenCostsComponents, only: [costs_header: 1]
  import CozyCheckoutWeb.BillingComponents, only: [billing_info: 1]
  import CozyCheckoutWeb.KitchenComponents, only: [ingredient_picker: 1]

  @impl true
  def mount(_, _, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Nákupy a ceny")
     |> assign(:food_context, %{})
     |> assign(:ingredients, Recipes.list_ingredients())
     |> assign(:ingredient_queries, %{})
     |> assign(:active_ingredient, nil)
     |> assign(:new_ingredient_line, nil)
     |> assign(:error, nil)
     |> assign(:line_errors, %{})
     |> assign(:preview, false)
     |> assign(:uploaded_docs, [])
     |> assign(:upload_failures, [])
     |> allow_upload(:receipt,
       accept: ~w(.pdf .jpg .jpeg .png),
       max_entries: 20,
       max_file_size: 10_000_000
     )}
  end

  @impl true
  def handle_params(params, _, socket) do
    socket = assign(socket, :review_queue, PriceImports.review_queue())

    case socket.assigns.live_action do
      :review ->
        PriceImports.reconcile(params["id"])
        PriceImports.prepare_review(params["id"])
        doc = PriceImports.get!(params["id"])

        if connected?(socket) and doc.state in ~w(queued processing),
          do: Process.send_after(self(), {:poll, doc.id}, 2000)

        {:noreply,
         socket
         |> assign(:purchase, nil)
         |> assign(:imports, [])
         |> assign(:purchases, [])
         |> assign(:source_doc, PriceImports.source_info!(doc.id))
         |> load_doc(doc)}

      action ->
        {:noreply,
         socket
         |> assign(:doc, nil)
         |> assign(:source_doc, nil)
         |> assign(
           :purchase,
           if(action in [:show, :edit], do: KitchenCosts.get_purchase!(params["id"]))
         )
         |> assign(:imports, socket.assigns.review_queue)
         |> assign(:older_imports, Enum.filter(PriceImports.list(), &(&1.state == "confirmed")))
         |> assign(:purchases, KitchenCosts.list_purchase_headers())}
    end
  end

  @impl true
  def handle_event("upload_validate", _, socket), do: {:noreply, socket}

  def handle_event("upload", _, socket) do
    results =
      consume_uploaded_entries(socket, :receipt, fn %{path: path}, entry ->
        result =
          with {:ok, bytes} <- File.read(path),
               do: PriceImports.upload_for_review(bytes, entry.client_name)

        {:ok, {entry.client_name, result}}
      end)

    docs = for {_, {:ok, doc}} <- results, do: doc
    failures = for {name, {:error, reason}} <- results, do: {name, error(reason)}

    socket =
      socket
      |> assign(:error, nil)
      |> assign(:uploaded_docs, Enum.uniq_by(docs, & &1.id))
      |> assign(:upload_failures, failures)
      |> assign(:review_queue, PriceImports.review_queue())

    case {docs, failures} do
      {[doc | _], []} ->
        {:noreply, push_navigate(socket, to: ~p"/admin/kitchen-costs/imports/#{doc.id}")}

      {[], []} ->
        {:noreply, assign(socket, :error, "Vyberte PDF nebo obrázky (nejvýše 20 souborů).")}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("cancel_upload", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :receipt, ref)}

  def handle_event("photo_error", params, socket),
    do:
      {:noreply,
       assign(
         socket,
         :error,
         "#{params["filename"] || "Fotku"} nelze převést. Vyberte JPEG, PNG nebo PDF do 10 MB."
       )}

  def handle_event("validate", %{"price_draft" => attrs}, socket), do: save_draft(socket, attrs)
  def handle_event("save_draft", %{"price_draft" => attrs}, socket), do: save_draft(socket, attrs)

  def handle_event("approve_conversion", %{"id" => id}, socket),
    do:
      result(
        socket,
        PriceImports.approve_conversion(socket.assigns.doc.id, socket.assigns.doc.revision, id)
      )

  def handle_event("reject_conversion", %{"index" => index}, socket) do
    update_line(socket, index, fn line ->
      Map.merge(line, %{
        "selected" => false,
        "conversion" => %{
          "kind" => "",
          "factor" => "",
          "measurement" => "estimate",
          "explanation" => ""
        }
      })
    end)
  end

  def handle_event("refresh_mappings", _, socket),
    do:
      result(
        socket,
        PriceImports.refresh_mappings(socket.assigns.doc.id, socket.assigns.doc.revision)
      )

  def handle_event("extract", _, socket) do
    response =
      result(socket, PriceImports.enqueue(socket.assigns.doc.id, socket.assigns.doc.revision))

    if elem(response, 1).assigns.doc.state == "queued",
      do: Process.send_after(self(), {:poll, socket.assigns.doc.id}, 2000)

    response
  end

  def handle_event("confirm", %{"price_draft" => attrs}, socket) do
    case PriceImports.confirm(socket.assigns.doc.id, socket.assigns.doc.revision, attrs,
           allow_duplicate: attrs["allow_duplicate"] == "true"
         ) do
      {:ok, doc} ->
        socket =
          socket
          |> assign(:review_queue, PriceImports.review_queue())
          |> load_doc(doc)
          |> put_flash(:success, "Vybrané ceny byly uloženy.")

        case next_doc(socket.assigns.review_queue, doc) do
          nil ->
            {:noreply, socket}

          next ->
            {:noreply, push_navigate(socket, to: ~p"/admin/kitchen-costs/imports/#{next.id}")}
        end

      {:error, {:line, number, cs}} ->
        {:noreply,
         socket
         |> assign(:attrs, attrs_with_lines(attrs))
         |> assign(:form, to_form(attrs, as: :price_draft))
         |> assign(:line_errors, %{number => error(cs)})}

      {:error, reason} ->
        {:noreply, assign(socket, :error, error(reason))}
    end
  end

  def handle_event("replace", _, socket),
    do: replacement(socket, PriceImports.replace(socket.assigns.doc.id))

  def handle_event("withdraw", _, socket),
    do: replacement(socket, PriceImports.replace(socket.assigns.doc.id, :price_import, true))

  def handle_event("replace_legacy", _, socket),
    do: replacement(socket, PriceImports.replace(socket.assigns.purchase.id, :legacy_purchase))

  def handle_event("withdraw_legacy", _, socket),
    do:
      replacement(
        socket,
        PriceImports.replace(socket.assigns.purchase.id, :legacy_purchase, true)
      )

  def handle_event("archive", _, socket) do
    case PriceImports.archive(socket.assigns.doc.id, socket.assigns.doc.revision) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/admin/kitchen-costs")}
      {:error, reason} -> {:noreply, assign(socket, :error, error(reason))}
    end
  end

  def handle_event("preview", _, socket), do: {:noreply, update(socket, :preview, &(!&1))}

  def handle_event("add_line", _, socket) do
    lines =
      socket.assigns.attrs["lines"] ++
        [%{"selected" => false, "source_name" => "", "unit" => "kg"}]

    save_draft(socket, Map.put(socket.assigns.attrs, "lines", lines))
  end

  def handle_event("open_ingredient_search", %{"index" => index}, socket),
    do: {:noreply, assign(socket, :active_ingredient, index)}

  def handle_event("close_ingredient_search", _, socket),
    do: {:noreply, assign(socket, :active_ingredient, nil)}

  def handle_event(
        "search_ingredients",
        %{"ingredient_search" => queries, "_target" => ["ingredient_search", index]},
        socket
      ) do
    socket =
      socket
      |> assign(
        :ingredient_queries,
        Map.put(socket.assigns.ingredient_queries, index, queries[index])
      )
      |> assign(:active_ingredient, index)

    update_line(
      socket,
      index,
      &Map.merge(&1, %{"ingredient_id" => "", "selected" => false, "remember" => false})
    )
  end

  def handle_event("select_ingredient", %{"index" => index, "id" => id}, socket) do
    if Enum.any?(socket.assigns.ingredients, &(&1.id == id)) do
      socket =
        socket
        |> assign(:active_ingredient, nil)
        |> assign(:ingredient_queries, Map.delete(socket.assigns.ingredient_queries, index))

      update_line(socket, index, &Map.merge(&1, %{"ingredient_id" => id, "remember" => false}))
    else
      {:noreply, socket}
    end
  end

  def handle_event("new_ingredient", %{"index" => index}, socket) do
    line = Enum.at(socket.assigns.attrs["lines"], String.to_integer(index))

    unit =
      case line["unit"] do
        u when u in ["g", "kg"] -> "kg"
        u when u in ["ml", "l"] -> "l"
        _ -> "ks"
      end

    {:noreply,
     socket
     |> assign(:new_ingredient_line, index)
     |> assign(
       :new_ingredient_form,
       to_form(Ingredient.changeset(%Ingredient{}, %{name: line["source_name"], base_unit: unit}))
     )}
  end

  def handle_event("close_new_ingredient", _, socket),
    do: {:noreply, assign(socket, :new_ingredient_line, nil)}

  def handle_event("save_new_ingredient", %{"ingredient" => attrs}, socket) do
    if editable?(socket.assigns.doc) and socket.assigns.new_ingredient_line do
      create_ingredient(socket, attrs)
    else
      {:noreply, assign(socket, :error, error(:not_editable))}
    end
  end

  defp create_ingredient(socket, attrs) do
    case Recipes.create_ingredient(attrs) do
      {:ok, ingredient} ->
        index = socket.assigns.new_ingredient_line

        socket =
          socket
          |> assign(:ingredients, Recipes.list_ingredients())
          |> assign(:new_ingredient_line, nil)

        update_line(socket, index, &Map.put(&1, "ingredient_id", ingredient.id))

      {:error, cs} ->
        {:noreply, assign(socket, :new_ingredient_form, to_form(cs))}
    end
  end

  @impl true
  def handle_info({:poll, id}, socket) do
    if socket.assigns.doc && socket.assigns.doc.id == id do
      {:ok, status} = PriceImports.reconcile(id)
      doc = socket.assigns.doc

      socket =
        if status.revision != doc.revision or status.state != doc.state,
          do: load_doc(socket, PriceImports.get!(id)),
          else: socket

      if status.state in ~w(queued processing), do: Process.send_after(self(), {:poll, id}, 2000)
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  defp save_draft(socket, attrs),
    do:
      result(socket, PriceImports.save(socket.assigns.doc.id, socket.assigns.doc.revision, attrs))

  defp update_line(socket, index, fun) do
    lines = List.update_at(socket.assigns.attrs["lines"], String.to_integer(index), fun)
    save_draft(socket, Map.put(socket.assigns.attrs, "lines", lines))
  end

  defp result(socket, {:ok, doc}), do: {:noreply, load_doc(socket, doc)}
  defp result(socket, {:error, reason}), do: {:noreply, assign(socket, :error, error(reason))}

  defp replacement(socket, {:ok, doc}),
    do: {:noreply, push_navigate(socket, to: ~p"/admin/kitchen-costs/imports/#{doc.id}")}

  defp replacement(socket, {:error, reason}),
    do: {:noreply, assign(socket, :error, error(reason))}

  defp load_doc(socket, doc) do
    attrs = Map.put_new(doc.draft, "lines", [])

    socket
    |> assign(:doc, doc)
    |> assign(:attrs, attrs)
    |> assign(:form, to_form(attrs, as: :price_draft))
    |> assign(:error, doc.error)
    |> assign(:line_errors, %{})
    |> assign(:configured, PriceImports.configured?())
  end

  defp attrs_with_lines(attrs), do: Map.update(attrs, "lines", [], &KitchenCosts.review_lines/1)
  defp editable?(doc), do: doc.state in ~w(draft review failed)

  defp next_doc(queue, doc) do
    {before, remaining} = Enum.split_while(queue, &(is_nil(doc) || &1.id != doc.id))
    others = if remaining == [], do: before, else: tl(remaining) ++ before
    Enum.find(others, &(&1.state in ~w(review draft failed))) || List.first(others)
  end

  defp checked?(v), do: v in [true, "true"]

  defp line_form(line, index),
    do: to_form(line, as: "price_draft[lines][#{index}]", id: "price-line-#{index}")

  defp calculated_price(line, ingredients) do
    with true <- PriceImports.decimal?(line["quantity"]),
         true <- PriceImports.decimal?(line["line_total"]),
         ingredient when not is_nil(ingredient) <-
           Enum.find(ingredients, &(&1.id == line["ingredient_id"])),
         {:ok, quantity} <-
           UnitConversion.calculate(line, ingredient.base_unit),
         true <- Decimal.positive?(quantity) do
      money(Decimal.div(Decimal.new(line["line_total"]), quantity)) <>
        " / " <> ingredient.base_unit
    else
      _ -> nil
    end
  end

  defp conversion_target(line, ingredients) do
    ingredient = Enum.find(ingredients, &(&1.id == line["ingredient_id"]))

    if ingredient && UnitConversion.kind(line["unit"], ingredient.base_unit),
      do: ingredient.base_unit
  end

  defp conversion_quantity(line, target) do
    case UnitConversion.calculate(line, target) do
      {:ok, quantity} ->
        CozyCheckoutWeb.CurrencyHelper.format_number(quantity,
          precision: 12,
          decimal_separator: ","
        )

      _ ->
        "—"
    end
  end

  defp conversion_form(line, index),
    do:
      to_form(line["conversion"] || %{},
        as: "price_draft[lines][#{index}][conversion]",
        id: "price-conversion-#{index}"
      )

  defp state("draft"), do: "Nový podklad"
  defp state("queued"), do: "Čeká na čtení"
  defp state("processing"), do: "Čtení podkladu…"
  defp state("review"), do: "Ke kontrole"
  defp state("failed"), do: "Čtení se nezdařilo"
  defp state("confirmed"), do: "Potvrzené ceny"
  defp upload_error(:too_large), do: "Soubor je větší než 10 MB."
  defp upload_error(:not_accepted), do: "Vyberte PDF, JPEG nebo PNG."
  defp upload_error(:too_many_files), do: "Najednou lze nahrát nejvýše 20 souborů."
  defp upload_error(_), do: "Nahrání se nezdařilo. Vyberte soubor znovu."
end
