defmodule CozyCheckoutWeb.PosLive.OrderManagement do
  use CozyCheckoutWeb, :live_view
  import CozyCheckoutWeb.ProductImageComponents

  alias CozyCheckout.{Sales, Catalog}
  alias CozyCheckout.Payments.QrCode
  alias CozyCheckoutWeb.{AdminAuth, AdminAuthRateLimiter}
  alias CozyCheckoutWeb.OrderItemGrouper

  @impl true
  def mount(%{"id" => order_id}, _session, socket) do
    if connected?(socket) do
      {:ok,
       socket
       |> assign(:order_id, order_id)
       |> assign(:selected_category_id, nil)
       |> assign(:show_unit_modal, false)
       |> assign(:selected_product, nil)
       |> assign(:show_payment_modal, false)
       |> assign(:show_payment_pin, false)
       |> assign(:payment_pin, "")
       |> assign(:payment_pin_mode, nil)
       |> assign(:payment_pin_authorized, false)
       |> assign(:payment_pin_configured, AdminAuth.enabled?())
       |> assign(:payment_method, nil)
       |> assign(:payment_qr_svg, nil)
       |> assign(:payment_invoice_number, nil)
       |> assign(:payment_preview_amount, nil)
       |> assign(:tips_amount, "0")
       |> assign(:discount_amount, "0")
       |> assign(:discount_reason, "")
       |> assign(:show_recalculate_modal, false)
       |> assign(:recalculated_total, nil)
       |> assign(:recalculated_items_total, nil)
       |> assign(:show_delete_confirm, false)
       |> assign(:item_to_delete, nil)
       |> assign(:show_empty_order_delete_confirm, false)
       |> assign(:empty_order_delete_pin_authorized, false)
       |> assign(:show_quantity_modal, false)
       |> assign(:quantity_product, nil)
       |> assign(:quantity_unit_amount, nil)
       |> assign(:split_mode, false)
       |> assign(:split_selection, %{})
       |> assign(:split_allocated, %{})
       |> assign(:split_payment_amount, nil)
       |> assign(:last_payment_amount, nil)
       |> load_order()
       |> load_products()
       |> assign(:show_success, false)}
    else
      {:ok,
       socket
       |> assign(:order_id, order_id)
       |> assign(:page_title, "Účet")
       |> assign(:selected_category_id, nil)
       |> assign(:show_unit_modal, false)
       |> assign(:selected_product, nil)
       |> assign(:show_payment_modal, false)
       |> assign(:show_payment_pin, false)
       |> assign(:payment_pin, "")
       |> assign(:payment_pin_mode, nil)
       |> assign(:payment_pin_authorized, false)
       |> assign(:payment_pin_configured, AdminAuth.enabled?())
       |> assign(:payment_method, nil)
       |> assign(:payment_qr_svg, nil)
       |> assign(:payment_invoice_number, nil)
       |> assign(:payment_preview_amount, nil)
       |> assign(:tips_amount, "0")
       |> assign(:discount_amount, "0")
       |> assign(:discount_reason, "")
       |> assign(:show_recalculate_modal, false)
       |> assign(:recalculated_total, nil)
       |> assign(:recalculated_items_total, nil)
       |> assign(:show_delete_confirm, false)
       |> assign(:item_to_delete, nil)
       |> assign(:show_empty_order_delete_confirm, false)
       |> assign(:empty_order_delete_pin_authorized, false)
       |> assign(:show_quantity_modal, false)
       |> assign(:quantity_product, nil)
       |> assign(:quantity_unit_amount, nil)
       |> assign(:split_mode, false)
       |> assign(:split_selection, %{})
       |> assign(:split_allocated, %{})
       |> assign(:split_payment_amount, nil)
       |> assign(:last_payment_amount, nil)
       |> load_order()
       |> load_products()
       |> assign(:show_success, false)}
    end
  end

  @impl true
  def handle_event("heartbeat", _params, socket) do
    # Keep the LiveView process alive - this prevents it from being garbage collected
    {:noreply, socket}
  end

  @impl true
  def handle_event("select_category", %{"category-id" => "all"}, socket) do
    {:noreply, assign(socket, :selected_category_id, nil)}
  end

  @impl true
  def handle_event("select_category", %{"category-id" => category_id}, socket) do
    {:noreply, assign(socket, :selected_category_id, category_id)}
  end

  @impl true
  def handle_event("add_product", %{"product-id" => product_id} = params, socket) do
    product = Enum.find(socket.assigns.products, &(&1.id == product_id))
    quantity = parse_quantity(params["quantity"])

    cond do
      is_nil(product) ->
        {:noreply, put_flash(socket, :error, "Tento produkt již není dostupný.")}

      # If 5+ button clicked, show quantity modal
      params["custom"] == "true" ->
        {:noreply,
         socket
         |> assign(:show_quantity_modal, true)
         |> assign(:quantity_product, product)
         |> assign(:quantity_unit_amount, nil)}

      # If product has unit amounts, show unit modal
      product && product.unit ->
        {:noreply,
         socket
         |> assign(:show_unit_modal, true)
         |> assign(:selected_product, product)
         |> assign(:pending_quantity, quantity)}

      # Otherwise add directly
      true ->
        add_multiple_items_to_order(socket, product_id, nil, quantity)
    end
  end

  @impl true
  def handle_event("add_pos_shortcut", %{"shortcut-id" => shortcut_id}, socket) do
    case Enum.find(socket.assigns.popular_shortcuts, &(&1.id == shortcut_id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Tato rychlá volba již není dostupná.")}

      shortcut when not is_nil(shortcut.unit_amount) ->
        if shortcut_amount_available?(shortcut) do
          add_multiple_items_to_order(socket, shortcut.product.id, shortcut.unit_amount, 1)
        else
          {:noreply,
           put_flash(
             socket,
             :error,
             "Množství této rychlé volby již není u produktu nastaveno. Upravte rychlou volbu."
           )}
        end

      shortcut ->
        add_product_to_order(socket, shortcut.product, 1)
    end
  end

  @impl true
  def handle_event("show_shortcut_quantity", %{"shortcut-id" => shortcut_id}, socket) do
    case Enum.find(socket.assigns.popular_shortcuts, &(&1.id == shortcut_id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Tato rychlá volba již není dostupná.")}

      shortcut ->
        if is_nil(shortcut.unit_amount) || shortcut_amount_available?(shortcut) do
          {:noreply,
           socket
           |> assign(:show_quantity_modal, true)
           |> assign(:quantity_product, shortcut.product)
           |> assign(:quantity_unit_amount, shortcut.unit_amount)}
        else
          {:noreply,
           put_flash(
             socket,
             :error,
             "Množství této rychlé volby již není u produktu nastaveno. Upravte rychlou volbu."
           )}
        end
    end
  end

  @impl true
  def handle_event("quick_add_unit_amount", %{"unit_amount" => unit_amount}, socket) do
    product_id = socket.assigns.selected_product.id
    quantity = socket.assigns[:pending_quantity] || 1

    socket =
      socket
      |> assign(:show_unit_modal, false)
      |> assign(:selected_product, nil)
      |> assign(:pending_quantity, nil)

    add_multiple_items_to_order(socket, product_id, unit_amount, quantity)
  end

  @impl true
  def handle_event("confirm_unit_amount", %{"unit_amount" => unit_amount}, socket) do
    product_id = socket.assigns.selected_product.id
    quantity = socket.assigns[:pending_quantity] || 1

    socket =
      socket
      |> assign(:show_unit_modal, false)
      |> assign(:selected_product, nil)
      |> assign(:pending_quantity, nil)

    add_multiple_items_to_order(socket, product_id, unit_amount, quantity)
  end

  @impl true
  def handle_event("cancel_unit_modal", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_unit_modal, false)
     |> assign(:selected_product, nil)
     |> assign(:pending_quantity, nil)}
  end

  @impl true
  def handle_event("show_custom_quantity", %{"product-id" => product_id}, socket) do
    product = Enum.find(socket.assigns.products, &(&1.id == product_id))

    if product do
      {:noreply,
       socket
       |> assign(:show_quantity_modal, true)
       |> assign(:quantity_product, product)
       |> assign(:quantity_unit_amount, nil)}
    else
      {:noreply, put_flash(socket, :error, "Tento produkt již není dostupný.")}
    end
  end

  @impl true
  def handle_event("cancel_quantity_modal", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_quantity_modal, false)
     |> assign(:quantity_product, nil)
     |> assign(:quantity_unit_amount, nil)}
  end

  @impl true
  def handle_event("add_with_quantity", %{"quantity" => quantity_str}, socket) do
    quantity = parse_quantity(quantity_str)
    product = socket.assigns.quantity_product
    unit_amount = socket.assigns[:quantity_unit_amount]

    socket =
      socket
      |> assign(:show_quantity_modal, false)
      |> assign(:quantity_product, nil)
      |> assign(:quantity_unit_amount, nil)

    cond do
      unit_amount ->
        add_multiple_items_to_order(socket, product.id, unit_amount, quantity)

      product && product.unit ->
        {:noreply,
         socket
         |> assign(:show_unit_modal, true)
         |> assign(:selected_product, product)
         |> assign(:pending_quantity, quantity)}

      product ->
        add_multiple_items_to_order(socket, product.id, nil, quantity)

      true ->
        {:noreply, put_flash(socket, :error, "Před zadáním počtu vyberte produkt.")}
    end
  end

  @impl true
  def handle_event("delete_item", params, socket) do
    item_id = params["item-id"] || params["item_id"]
    order_item = Enum.find(socket.assigns.order.order_items, &(&1.id == item_id))

    if order_item do
      {:noreply,
       socket
       |> assign(:show_delete_confirm, true)
       |> assign(:item_to_delete, order_item)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("cancel_delete", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_delete_confirm, false)
     |> assign(:item_to_delete, nil)}
  end

  @impl true
  def handle_event("confirm_delete", _params, socket) do
    order_item = socket.assigns.item_to_delete

    if order_item do
      {:ok, _} = Sales.delete_order_item(order_item)
      {:ok, _order} = Sales.recalculate_order_total(socket.assigns.order)

      {:noreply,
       socket
       |> assign(:show_delete_confirm, false)
       |> assign(:item_to_delete, nil)
       |> load_order()}
    else
      {:noreply,
       socket
       |> assign(:show_delete_confirm, false)
       |> assign(:item_to_delete, nil)}
    end
  end

  @impl true
  def handle_event("expand_group", params, socket) do
    product_id = params["product-id"] || params["product_id"]
    unit_amount_str = params["unit-amount"] || params["unit_amount"] || params["value"]

    unit_amount = parse_unit_amount(unit_amount_str)

    grouped_items =
      OrderItemGrouper.expand_group(socket.assigns.grouped_items, product_id, unit_amount)

    {:noreply, assign(socket, :grouped_items, grouped_items)}
  end

  @impl true
  def handle_event("collapse_group", params, socket) do
    product_id = params["product-id"] || params["product_id"]
    unit_amount_str = params["unit-amount"] || params["unit_amount"] || params["value"]

    unit_amount = parse_unit_amount(unit_amount_str)

    grouped_items =
      OrderItemGrouper.collapse_group(socket.assigns.grouped_items, product_id, unit_amount)

    {:noreply, assign(socket, :grouped_items, grouped_items)}
  end

  @impl true
  def handle_event("toggle_service_order", _params, socket) do
    case Sales.toggle_service_order(socket.assigns.order) do
      {:ok, _order} ->
        {:noreply,
         socket
         |> load_order()
         |> put_flash(:info, "Typ účtu byl změněn.")}

      {:error, :cannot_convert_paid_order} ->
        {:noreply, put_flash(socket, :error, "Zaplacené účty nelze převést.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Typ účtu se nepodařilo změnit.")}
    end
  end

  @impl true
  def handle_event("back_to_guests", _params, socket) do
    {:noreply, push_navigate(socket, to: ~p"/pos")}
  end

  @impl true
  def handle_event("request_delete_empty_order", _params, socket) do
    if deletable_empty_order?(socket.assigns.order) do
      {:noreply, request_payment_pin(socket, :delete_empty_order)}
    else
      {:noreply,
       put_flash(socket, :error, "Smazat lze pouze prázdný nezaplacený účet s nulovou částkou.")}
    end
  end

  @impl true
  def handle_event("cancel_empty_order_delete", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_empty_order_delete_confirm, false)
     |> assign(:empty_order_delete_pin_authorized, false)}
  end

  @impl true
  def handle_event("confirm_delete_empty_order", _params, socket) do
    if socket.assigns.empty_order_delete_pin_authorized and
         deletable_empty_order?(socket.assigns.order) do
      case Sales.delete_empty_order(socket.assigns.order) do
        {:ok, _deleted_order} ->
          {:noreply,
           socket
           |> assign(:show_empty_order_delete_confirm, false)
           |> assign(:empty_order_delete_pin_authorized, false)
           |> push_navigate(to: ~p"/pos")
           |> put_flash(:info, "Prázdný účet byl smazán.")}

        {:error, _reason} ->
          {:noreply,
           socket
           |> assign(:show_empty_order_delete_confirm, false)
           |> assign(:empty_order_delete_pin_authorized, false)
           |> put_flash(:error, "Tento účet již nelze smazat.")}
      end
    else
      {:noreply,
       socket
       |> assign(:show_empty_order_delete_confirm, false)
       |> assign(:empty_order_delete_pin_authorized, false)
       |> put_flash(:error, "Ke smazání prázdného účtu je nutný PIN obsluhy.")}
    end
  end

  @impl true
  def handle_event("hide_success", _params, socket) do
    {:noreply, assign(socket, :show_success, false)}
  end

  @impl true
  def handle_event("enter_split_mode", _params, socket) do
    # Reset selection only — keep allocated so previously-paid quantities can't be double-paid
    {:noreply,
     socket
     |> assign(:split_mode, true)
     |> assign(:split_selection, %{})}
  end

  @impl true
  def handle_event("exit_split_mode", _params, socket) do
    # Keep split_allocated alive so re-entering split mode still respects past payments
    {:noreply,
     socket
     |> assign(:split_mode, false)
     |> assign(:split_selection, %{})
     |> assign(:split_payment_amount, nil)
     |> assign(:last_payment_amount, nil)
     |> assign(:show_payment_modal, false)
     |> assign(:payment_method, nil)}
  end

  @impl true
  def handle_event(
        "split_adjust",
        %{"product-id" => product_id, "unit-amount" => unit_amount_str, "delta" => delta_str},
        socket
      ) do
    unit_amount = parse_unit_amount(unit_amount_str)
    key = {product_id, unit_amount}

    group =
      Enum.find(socket.assigns.grouped_items, fn g ->
        g.product.id == product_id && decimals_equal?(g.unit_amount, unit_amount)
      end)

    if group do
      allocated_qty = Map.get(socket.assigns.split_allocated, key, 0)
      total_qty = Decimal.round(group.total_quantity, 0) |> Decimal.to_integer()
      max_available = max(0, total_qty - allocated_qty)
      current_qty = Map.get(socket.assigns.split_selection, key, 0)
      delta = String.to_integer(delta_str)
      new_qty = (current_qty + delta) |> max(0) |> min(max_available)

      new_selection = Map.put(socket.assigns.split_selection, key, new_qty)
      {:noreply, assign(socket, :split_selection, new_selection)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("open_split_payment_modal", _params, socket) do
    {:noreply, request_payment_pin(socket, :split)}
  end

  @impl true
  def handle_event("open_payment_modal", _params, socket) do
    {:noreply, request_payment_pin(socket, :full)}
  end

  def handle_event("authorize_payment", %{"payment_pin" => pin}, socket) do
    rate_limit_key = pin_rate_limit_key(socket.assigns.payment_pin_mode)

    cond do
      not AdminAuth.enabled?() ->
        {:noreply,
         socket
         |> assign(:show_payment_pin, false)
         |> put_flash(:error, "PIN obsluhy není nastaven.")}

      not AdminAuthRateLimiter.allowed?(rate_limit_key) ->
        {:noreply,
         socket
         |> assign(:payment_pin, "")
         |> put_flash(
           :error,
           "Příliš mnoho chybných pokusů o PIN. Počkejte minutu a zkuste to znovu."
         )}

      AdminAuth.verify_pin(pin) ->
        AdminAuthRateLimiter.reset(rate_limit_key)

        case socket.assigns.payment_pin_mode do
          :delete_empty_order ->
            {:noreply,
             socket
             |> assign(:payment_pin_authorized, false)
             |> assign(:empty_order_delete_pin_authorized, true)
             |> assign(:show_payment_pin, false)
             |> assign(:payment_pin, "")
             |> assign(:payment_pin_mode, nil)
             |> assign(:show_empty_order_delete_confirm, true)}

          mode when mode in [:split, :full] ->
            {:noreply,
             socket
             |> assign(:payment_pin_authorized, true)
             |> assign(:show_payment_pin, false)
             |> assign(:payment_pin, "")
             |> prepare_payment_modal(mode)}

          _ ->
            {:noreply,
             socket
             |> assign(:payment_pin_authorized, false)
             |> assign(:show_payment_pin, false)
             |> assign(:payment_pin, "")
             |> assign(:payment_pin_mode, nil)
             |> put_flash(:error, "Žádná akce nečeká na ověření PINem.")}
        end

      true ->
        AdminAuthRateLimiter.record_failure(rate_limit_key)

        {:noreply,
         socket
         |> assign(:payment_pin, "")
         |> put_flash(:error, "Nesprávný PIN")}
    end
  end

  def handle_event("cancel_payment_pin", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_payment_pin, false)
     |> assign(:payment_pin, "")
     |> assign(:payment_pin_mode, nil)
     |> assign(:payment_pin_authorized, false)
     |> assign(:empty_order_delete_pin_authorized, false)
     |> assign(:show_empty_order_delete_confirm, false)
     |> assign(:split_payment_amount, nil)}
  end

  @impl true
  def handle_event("close_payment_modal", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_payment_modal, false)
     |> assign(:payment_pin_authorized, false)
     |> assign(:payment_pin_mode, nil)
     |> assign(:payment_method, nil)
     |> assign(:payment_qr_svg, nil)
     |> assign(:payment_invoice_number, nil)
     |> assign(:payment_preview_amount, nil)}
  end

  @impl true
  def handle_event("update_payment_fields", params, socket) do
    {:noreply,
     socket
     |> assign(:tips_amount, params["tips_amount"] || "0")
     |> assign(:discount_amount, params["discount_amount"] || "0")
     |> assign(:discount_reason, params["discount_reason"] || "")}
  end

  @impl true
  def handle_event("select_payment_method", %{"method" => "cash"}, socket) do
    if socket.assigns.payment_pin_authorized do
      handle_cash_payment(socket)
    else
      {:noreply, put_flash(socket, :error, "Nejprve zadejte platební PIN.")}
    end
  end

  @impl true
  def handle_event("open_recalculate_modal", _params, socket) do
    items_total =
      socket.assigns.order.order_items
      |> Enum.reduce(Decimal.new("0"), fn item, acc ->
        Decimal.add(acc, item.subtotal)
      end)

    {:noreply,
     socket
     |> assign(:show_recalculate_modal, true)
     |> assign(:recalculated_items_total, items_total)
     |> assign(:recalculated_total, Sales.calculate_order_total(socket.assigns.order))}
  end

  @impl true
  def handle_event("close_recalculate_modal", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_recalculate_modal, false)
     |> assign(:recalculated_total, nil)
     |> assign(:recalculated_items_total, nil)}
  end

  @impl true
  def handle_event("apply_recalculation", _params, socket) do
    case Sales.recalculate_order_total(socket.assigns.order) do
      {:ok, _order} ->
        {:noreply,
         socket
         |> assign(:show_recalculate_modal, false)
         |> assign(:recalculated_total, nil)
         |> assign(:recalculated_items_total, nil)
         |> load_order()
         |> put_flash(:info, "Celková částka byla aktualizována.")}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Celkovou částku se nepodařilo aktualizovat.")}
    end
  end

  @impl true
  def handle_event("select_payment_method", %{"method" => "qr_code"}, socket) do
    if socket.assigns.payment_pin_authorized do
      show_qr_payment_preview(socket)
    else
      {:noreply, put_flash(socket, :error, "Nejprve zadejte platební PIN.")}
    end
  end

  @impl true
  def handle_event("confirm_qr_payment", _params, socket) do
    if socket.assigns.payment_pin_authorized do
      record_qr_payment(socket)
    else
      {:noreply, put_flash(socket, :error, "Nejprve zadejte platební PIN.")}
    end
  end

  defp handle_cash_payment(socket) do
    case socket.assigns.split_payment_amount do
      nil ->
        tips = parse_decimal(socket.assigns.tips_amount)
        discount = parse_decimal(socket.assigns.discount_amount)

        items_total =
          socket.assigns.order.order_items
          |> Enum.reduce(Decimal.new("0"), fn item, acc ->
            Decimal.add(acc, item.subtotal)
          end)

        new_total =
          items_total
          |> Decimal.sub(discount)
          |> Decimal.add(tips)

        order_update_attrs = %{
          "tips_amount" => Decimal.to_string(tips),
          "discount_amount" => Decimal.to_string(discount),
          "discount_reason" => socket.assigns.discount_reason,
          "total_amount" => Decimal.to_string(new_total)
        }

        payment_amount =
          outstanding_balance(%{
            socket.assigns.order
            | total_amount: new_total
          })

        payment_attrs = %{
          "order_id" => socket.assigns.order_id,
          "amount" => Decimal.to_string(payment_amount),
          "payment_method" => "cash",
          "payment_date" => CozyCheckout.LocalClock.today()
        }

        case Sales.create_payment_with_order_update(
               socket.assigns.order,
               order_update_attrs,
               payment_attrs
             ) do
          {:ok, payment} ->
            {:noreply,
             socket
             |> assign(:payment_method, "cash_success")
             |> assign(:payment_pin_authorized, false)
             |> assign(:payment_invoice_number, payment.invoice_number)
             |> assign(:last_payment_amount, payment_amount)
             |> load_order()}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Platbu se nepodařilo vytvořit.")}
        end

      split_amount ->
        payment_attrs = %{
          "order_id" => socket.assigns.order_id,
          "amount" => Decimal.to_string(split_amount),
          "payment_method" => "cash",
          "payment_date" => CozyCheckout.LocalClock.today()
        }

        case Sales.create_payment(payment_attrs) do
          {:ok, payment} ->
            new_allocated =
              merge_selection_into_allocated(
                socket.assigns.split_allocated,
                socket.assigns.split_selection
              )

            {:noreply,
             socket
             |> assign(:payment_method, "cash_success")
             |> assign(:payment_pin_authorized, false)
             |> assign(:payment_invoice_number, payment.invoice_number)
             |> assign(:last_payment_amount, split_amount)
             |> assign(:split_selection, %{})
             |> assign(:split_allocated, new_allocated)
             |> assign(:split_payment_amount, nil)
             |> load_order()}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Platbu se nepodařilo vytvořit.")}
        end
    end
  end

  defp show_qr_payment_preview(socket) do
    bank_account = Application.get_env(:cozy_checkout, :bank_account, "123456789/0100")

    case socket.assigns.split_payment_amount do
      nil ->
        payment_amount =
          outstanding_balance(%{
            socket.assigns.order
            | total_amount: adjusted_order_total(socket)
          })

        qr_svg =
          QrCode.generate_qr_svg(%{
            account_number: bank_account,
            amount: payment_amount,
            currency: "CZK",
            variable_symbol: socket.assigns.order.order_number,
            message: "Účet #{socket.assigns.order.order_number}"
          })

        {:noreply,
         socket
         |> assign(:payment_method, "qr_preview")
         |> assign(:payment_qr_svg, qr_svg)
         |> assign(:payment_preview_amount, payment_amount)}

      split_amount ->
        order = socket.assigns.order

        qr_svg =
          QrCode.generate_qr_svg(%{
            account_number: bank_account,
            amount: split_amount,
            currency: "CZK",
            variable_symbol: order.order_number,
            message: "Účet #{order.order_number}"
          })

        {:noreply,
         socket
         |> assign(:payment_method, "qr_preview")
         |> assign(:payment_qr_svg, qr_svg)
         |> assign(:payment_preview_amount, split_amount)}
    end
  end

  defp record_qr_payment(socket) do
    socket = load_order(socket)

    amount =
      socket.assigns.split_payment_amount || socket.assigns.payment_preview_amount ||
        outstanding_balance(socket.assigns.order)

    if not Decimal.equal?(amount, current_qr_payment_amount(socket)) do
      {:noreply,
       socket
       |> assign(:payment_method, nil)
       |> assign(:payment_qr_svg, nil)
       |> assign(:payment_preview_amount, nil)
       |> put_flash(
         :error,
         "Účet se po vygenerování QR kódu změnil. Vytvořte nový QR kód."
       )}
    else
      payment_attrs = %{
        "order_id" => socket.assigns.order_id,
        "amount" => Decimal.to_string(amount),
        "payment_method" => "qr_code",
        "payment_date" => CozyCheckout.LocalClock.today()
      }

      record_qr_payment(socket, amount, payment_attrs)
    end
  end

  defp record_qr_payment(socket, amount, payment_attrs) do
    payment_result =
      if socket.assigns.split_payment_amount do
        Sales.create_payment(payment_attrs)
      else
        Sales.create_payment_with_order_update(
          socket.assigns.order,
          order_payment_adjustment_attrs(socket),
          payment_attrs
        )
      end

    case payment_result do
      {:ok, payment} ->
        socket =
          if socket.assigns.split_payment_amount do
            new_allocated =
              merge_selection_into_allocated(
                socket.assigns.split_allocated,
                socket.assigns.split_selection
              )

            socket
            |> assign(:split_selection, %{})
            |> assign(:split_allocated, new_allocated)
            |> assign(:split_payment_amount, nil)
          else
            socket
          end

        {:noreply,
         socket
         |> assign(:payment_method, "qr_success")
         |> assign(:payment_pin_authorized, false)
         |> assign(:payment_invoice_number, payment.invoice_number)
         |> assign(:last_payment_amount, amount)
         |> load_order()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Platbu se nepodařilo zaznamenat.")}
    end
  end

  defp outstanding_balance(order) do
    total_paid =
      order.id
      |> Sales.list_payments_for_order()
      |> Enum.reduce(Decimal.new("0"), fn payment, total ->
        Decimal.add(total, payment.amount)
      end)

    Decimal.sub(order.total_amount, total_paid)
  end

  defp adjusted_order_total(socket) do
    items_total =
      socket.assigns.order.order_items
      |> Enum.reduce(Decimal.new("0"), fn item, total ->
        if is_nil(item.deleted_at), do: Decimal.add(total, item.subtotal), else: total
      end)

    items_total
    |> Decimal.sub(parse_decimal(socket.assigns.discount_amount))
    |> Decimal.add(parse_decimal(socket.assigns.tips_amount))
  end

  defp order_payment_adjustment_attrs(socket) do
    %{
      "tips_amount" => Decimal.to_string(parse_decimal(socket.assigns.tips_amount)),
      "discount_amount" => Decimal.to_string(parse_decimal(socket.assigns.discount_amount)),
      "discount_reason" => socket.assigns.discount_reason,
      "total_amount" => Decimal.to_string(adjusted_order_total(socket))
    }
  end

  defp current_qr_payment_amount(%{assigns: %{split_payment_amount: split_amount} = assigns})
       when not is_nil(split_amount) do
    calc_split_total(assigns.grouped_items, assigns.split_selection)
  end

  defp current_qr_payment_amount(socket) do
    outstanding_balance(%{
      socket.assigns.order
      | total_amount: adjusted_order_total(socket)
    })
  end

  defp request_payment_pin(socket, mode) do
    rate_limit_key = pin_rate_limit_key(mode)

    cond do
      not AdminAuth.enabled?() ->
        put_flash(socket, :error, "PIN obsluhy není nastaven.")

      not AdminAuthRateLimiter.allowed?(rate_limit_key) ->
        put_flash(
          socket,
          :error,
          "Příliš mnoho chybných pokusů o PIN. Počkejte minutu a zkuste to znovu."
        )

      true ->
        socket
        |> assign(:show_payment_pin, true)
        |> assign(:payment_pin, "")
        |> assign(:payment_pin_mode, mode)
        |> assign(:payment_pin_authorized, false)
        |> assign(:empty_order_delete_pin_authorized, false)
        |> assign(:show_empty_order_delete_confirm, false)
        |> assign(:show_payment_modal, false)
    end
  end

  defp pin_rate_limit_key(:delete_empty_order), do: :pos_empty_order_delete
  defp pin_rate_limit_key(_mode), do: :pos_payment

  defp deletable_empty_order?(order) do
    order.status == "open" and Decimal.equal?(order.total_amount, Decimal.new("0")) and
      order.order_items == [] and
      Enum.all?(order.payments, & &1.deleted_at)
  end

  defp prepare_payment_modal(socket, :split) do
    split_amount = calc_split_total(socket.assigns.grouped_items, socket.assigns.split_selection)

    socket
    |> assign(:split_payment_amount, split_amount)
    |> assign(:show_payment_modal, true)
    |> assign(:payment_method, nil)
    |> assign(:payment_qr_svg, nil)
    |> assign(:payment_invoice_number, nil)
    |> assign(:payment_preview_amount, nil)
  end

  defp prepare_payment_modal(socket, :full) do
    socket
    |> assign(:split_payment_amount, nil)
    |> assign(:show_payment_modal, true)
    |> assign(:payment_method, nil)
    |> assign(:payment_qr_svg, nil)
    |> assign(:payment_invoice_number, nil)
    |> assign(:payment_preview_amount, nil)
    |> assign(
      :tips_amount,
      Decimal.to_string(socket.assigns.order.tips_amount || Decimal.new("0"))
    )
    |> assign(
      :discount_amount,
      Decimal.to_string(socket.assigns.order.discount_amount || Decimal.new("0"))
    )
    |> assign(:discount_reason, socket.assigns.order.discount_reason || "")
  end

  defp add_item_to_order(socket, product_id, unit_amount) do
    attrs = %{
      "order_id" => socket.assigns.order_id,
      "product_id" => product_id,
      "quantity" => "1",
      "unit_amount" => unit_amount
    }

    case Sales.create_order_item(attrs) do
      {:ok, _order_item} ->
        {:ok, _order} = Sales.recalculate_order_total(socket.assigns.order)

        {:noreply,
         socket
         |> load_order()
         |> assign(:show_success, true)
         |> push_event("item-added", %{})}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Položku se nepodařilo přidat.")}
    end
  end

  defp load_order(socket) do
    order = Sales.get_order!(socket.assigns.order_id)

    page_title =
      cond do
        # Standalone order (no booking)
        is_nil(order.booking_id) -> "Účet: #{order.name}"
        # Regular order with guest
        order.guest -> "Účet: #{order.guest.name}"
        # Fallback
        true -> "Účet: #{order.name || "Neznámý"}"
      end

    grouped_items = OrderItemGrouper.group_order_items(order.order_items)

    socket
    |> assign(:order, order)
    |> assign(:grouped_items, grouped_items)
    |> assign(:page_title, page_title)
  end

  defp load_products(socket) do
    categories = Catalog.list_pos_categories()
    all_products = Catalog.list_pos_products()

    products_with_prices = enrich_products_with_prices(all_products)
    products_by_id = Map.new(products_with_prices, &{&1.id, &1})

    popular_shortcuts =
      Catalog.list_pos_shortcuts()
      |> Enum.map(fn shortcut ->
        product = Map.fetch!(products_by_id, shortcut.product.id)
        Map.put(shortcut, :product, product)
      end)

    socket
    |> assign(:categories, categories)
    |> assign(:products, products_with_prices)
    |> assign(:popular_shortcuts, popular_shortcuts)
  end

  defp add_product_to_order(socket, product, quantity) do
    cond do
      product.unit ->
        {:noreply,
         socket
         |> assign(:show_unit_modal, true)
         |> assign(:selected_product, product)
         |> assign(:pending_quantity, quantity)}

      true ->
        add_multiple_items_to_order(socket, product.id, nil, quantity)
    end
  end

  defp shortcut_amount_available?(shortcut) do
    shortcut.product.default_unit_amounts
    |> parse_default_amounts()
    |> Enum.any?(fn amount ->
      case decimal_amount(amount) do
        %Decimal{} = decimal -> Decimal.equal?(decimal, shortcut.unit_amount)
        nil -> false
      end
    end)
  end

  defp enrich_products_with_prices(products) do
    Enum.map(products, fn product ->
      pricelist = Catalog.get_active_pricelist_for_product(product.id)

      pricing_info =
        if pricelist do
          cond do
            pricelist.price_tiers && pricelist.price_tiers != [] ->
              %{type: :tiers, tiers: pricelist.price_tiers}

            pricelist.price ->
              %{type: :single, price: pricelist.price}

            true ->
              %{type: :none}
          end
        else
          %{type: :none}
        end

      Map.put(product, :pricing_info, pricing_info)
    end)
  end

  defp filter_products(products, category_id) do
    if is_nil(category_id) do
      products
    else
      Enum.filter(products, fn product -> product.category_id == category_id end)
    end
  end

  defp parse_default_amounts(amounts_str) when is_binary(amounts_str) and amounts_str != "" do
    case Jason.decode(amounts_str) do
      {:ok, amounts} when is_list(amounts) -> amounts
      _ -> []
    end
  end

  defp parse_default_amounts(_), do: []

  defp parse_unit_amount(""), do: nil
  defp parse_unit_amount(nil), do: nil

  defp parse_unit_amount(unit_amount_str) when is_binary(unit_amount_str) do
    case Decimal.parse(unit_amount_str) do
      {amount, _} -> amount
      :error -> nil
    end
  end

  defp parse_unit_amount(_), do: nil

  defp parse_decimal(""), do: Decimal.new("0")
  defp parse_decimal(nil), do: Decimal.new("0")

  defp parse_decimal(value) when is_binary(value) do
    case Decimal.parse(value) do
      {amount, _} -> amount
      :error -> Decimal.new("0")
    end
  end

  defp parse_decimal(_), do: Decimal.new("0")

  defp parse_quantity(nil), do: 1
  defp parse_quantity(""), do: 1

  defp parse_quantity(value) when is_binary(value) do
    case Integer.parse(value) do
      {qty, _} when qty > 0 -> qty
      _ -> 1
    end
  end

  defp parse_quantity(value) when is_integer(value) and value > 0, do: value
  defp parse_quantity(_), do: 1

  defp add_multiple_items_to_order(socket, product_id, unit_amount, quantity) do
    # Add items one by one (could be optimized with bulk insert later)
    results =
      Enum.reduce(1..quantity, {:ok, socket}, fn _i, {:ok, acc_socket} ->
        add_item_to_order(acc_socket, product_id, unit_amount)
        |> then(fn {:noreply, updated_socket} -> {:ok, updated_socket} end)
      end)

    case results do
      {:ok, updated_socket} -> {:noreply, updated_socket}
      error -> error
    end
  end

  defp total_out_of_sync?(order) do
    items_total =
      order.order_items
      |> Enum.reduce(Decimal.new("0"), fn item, acc ->
        Decimal.add(acc, item.subtotal)
      end)

    !Decimal.equal?(order.total_amount, items_total)
  end

  defp format_item_timestamp(datetime) do
    if is_nil(datetime), do: "", else: do_format_timestamp(datetime)
  end

  defp do_format_timestamp(datetime) do
    today = Date.utc_today()
    item_date = DateTime.to_date(datetime)

    if Date.compare(item_date, today) == :eq do
      # Today: show just time
      Calendar.strftime(datetime, "%H:%M")
    else
      # Other day: show date and time
      Calendar.strftime(datetime, "%d.%m. %Y %Y, %H:%M")
    end
  end

  defp size_price_label(tier, unit) do
    amount = decimal_amount(tier["unit_amount"] || tier[:unit_amount])
    price = decimal_amount(tier["price"] || tier[:price])
    "#{format_number(amount)} #{unit} · #{format_currency(price)}"
  end

  defp get_price_for_amount(product, amount) do
    if product.pricing_info && product.pricing_info.type == :tiers do
      case decimal_amount(amount) do
        nil ->
          nil

        amount ->
          tier =
            Enum.find(product.pricing_info.tiers, fn tier ->
              tier_amount = tier["unit_amount"] || tier[:unit_amount]

              case decimal_amount(tier_amount) do
                nil -> false
                decimal -> Decimal.equal?(decimal, amount)
              end
            end)

          if tier do
            price = tier["price"] || tier[:price]
            if is_struct(price, Decimal), do: price, else: Decimal.new(to_string(price))
          end
      end
    else
      product.pricing_info && product.pricing_info.type == :single && product.pricing_info.price
    end
  end

  defp decimal_amount(%Decimal{} = amount), do: amount

  defp decimal_amount(amount) when is_integer(amount) or is_float(amount),
    do: Decimal.new(to_string(amount))

  defp decimal_amount(amount) when is_binary(amount) do
    case Decimal.parse(amount) do
      {decimal, _} -> decimal
      :error -> nil
    end
  end

  defp decimal_amount(_), do: nil

  # --- Split bill helpers ---

  defp calc_split_total(grouped_items, selection) do
    Enum.reduce(selection, Decimal.new("0"), fn {{product_id, unit_amount}, qty}, acc ->
      if qty > 0 do
        group =
          Enum.find(grouped_items, fn g ->
            g.product.id == product_id && decimals_equal?(g.unit_amount, unit_amount)
          end)

        if group && Decimal.gt?(group.total_quantity, 0) do
          price_per_qty = Decimal.div(group.total_price, group.total_quantity)
          item_total = Decimal.mult(price_per_qty, Decimal.new(qty))
          Decimal.add(acc, item_total)
        else
          acc
        end
      else
        acc
      end
    end)
  end

  defp merge_selection_into_allocated(allocated, selection) do
    Enum.reduce(selection, allocated, fn {key, qty}, acc ->
      current = Map.get(acc, key, 0)
      Map.put(acc, key, current + qty)
    end)
  end

  defp decimals_equal?(nil, nil), do: true
  defp decimals_equal?(nil, _), do: false
  defp decimals_equal?(_, nil), do: false
  defp decimals_equal?(a, b), do: Decimal.equal?(a, b)
end
