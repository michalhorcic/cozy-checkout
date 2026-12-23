defmodule CozyCheckout.Sales do
  @moduledoc """
  The Sales context.
  """

  import Ecto.Query, warn: false
  alias CozyCheckout.Repo

  alias CozyCheckout.Sales.{AccountStamps, Order, OrderItem, Payment}
  alias CozyCheckout.Catalog
  alias CozyCheckout.Bookings
  alias CozyCheckout.Inventory
  alias CozyCheckout.Workers.AbraSyncWorker

  ## Orders

  @doc """
  Suggests a least-used stamp with one query over all open accounts.
  Legacy accounts participate using their stable ID-based stamp.
  """
  def suggest_account_stamp do
    Order
    |> where([o], is_nil(o.deleted_at) and o.status in ["open", "partially_paid"])
    |> select([o], map(o, [:id, :account_stamp]))
    |> Repo.all()
    |> AccountStamps.suggest()
  end

  defp assign_account_stamp(%Ecto.Changeset{valid?: true} = changeset) do
    if Ecto.Changeset.get_field(changeset, :account_stamp) do
      changeset
    else
      Ecto.Changeset.put_change(changeset, :account_stamp, suggest_account_stamp())
    end
  end

  defp assign_account_stamp(changeset), do: changeset

  @doc """
  Lists open POS accounts, including historical accounts linked to bookings.
  """
  def list_open_orders(is_service_order \\ false) do
    Order
    |> where([o], is_nil(o.deleted_at))
    |> where([o], o.status in ["open", "partially_paid"])
    |> where([o], o.is_service_order == ^is_service_order)
    |> preload(:guest)
    |> order_by([o], asc: o.name, asc: o.order_number)
    |> Repo.all()
  end

  @doc """
  Personal spending for current stays (including paid accounts) and open standalone
  accounts. Uses one joined query, excludes service accounts, cancellations and tips.
  """
  def bar_leaderboard do
    today = Date.utc_today()

    Order
    |> join(:left, [o], b in CozyCheckout.Bookings.Booking, on: b.id == o.booking_id)
    |> join(:left, [o, b], g in assoc(o, :guest))
    |> where([o], is_nil(o.deleted_at) and o.is_service_order == false)
    |> where([o], o.status in ["open", "partially_paid", "paid"])
    |> where(
      [o, b],
      (is_nil(o.booking_id) and o.status in ["open", "partially_paid"]) or
        (not is_nil(o.guest_id) and is_nil(b.deleted_at) and b.status == "active" and
           b.check_in_date <= ^today and
           (is_nil(b.check_out_date) or b.check_out_date >= ^today))
    )
    |> preload([o, b, g], guest: g)
    |> Repo.all()
    |> CozyCheckout.Sales.BarLeaderboard.rank()
  end

  @doc """
  Returns the list of active bookings with their open order counts.
  """
  def list_active_bookings_with_orders do
    bookings = Bookings.list_active_bookings()

    Enum.map(bookings, fn booking ->
      open_orders_count =
        Order
        |> where([o], o.booking_id == ^booking.id)
        |> where([o], is_nil(o.deleted_at))
        |> where([o], o.status in ["open", "partially_paid"])
        |> Repo.aggregate(:count, :id)

      Map.put(booking, :open_orders_count, open_orders_count)
    end)
  end

  @doc """
  Gets or creates an open order for a booking.
  Returns {:needs_guest_selection, guests} if booking has multiple guests and no orders exist.
  Returns {:multiple, orders} if multiple open orders exist (requires manual order selection).
  Returns {:ok, order} if a single order exists or was created.
  """
  def get_or_create_booking_order(booking_id, is_service_order \\ false) do
    open_orders =
      Order
      |> where([o], o.booking_id == ^booking_id)
      |> where([o], is_nil(o.deleted_at))
      |> where([o], o.status in ["open", "partially_paid"])
      |> where([o], o.is_service_order == ^is_service_order)
      |> preload([:guest, booking: :guest, order_items: :product, payments: []])
      |> order_by([o], desc: o.inserted_at)
      |> Repo.all()
      |> Enum.map(fn order ->
        order_items = Enum.reject(order.order_items, & &1.deleted_at)
        %{order | order_items: order_items}
      end)

    case open_orders do
      [] ->
        # Check if booking has multiple guests
        booking_guests = Bookings.list_booking_guests(booking_id)

        case booking_guests do
          [_single_guest] ->
            # Only one guest - auto-create order
            guest_id = hd(booking_guests).guest_id

            {:ok, order} =
              create_order(%{
                "booking_id" => booking_id,
                "guest_id" => guest_id,
                "status" => "open",
                "is_service_order" => is_service_order
              })

            {:ok, get_order!(order.id)}

          multiple_guests when length(multiple_guests) > 1 ->
            # Multiple guests - need selection
            {:needs_guest_selection, multiple_guests}
        end

      [order] ->
        # Check if booking has multiple guests
        booking_guests = Bookings.list_booking_guests(order.booking_id)

        if length(booking_guests) > 1 do
          # Multiple guests but only 1 order - still allow creating more orders
          {:multiple, [order]}
        else
          # Single guest, single order
          {:ok, order}
        end

      orders when length(orders) > 1 ->
        {:multiple, orders}
    end
  end

  @doc """
  Creates an order for a specific guest in a booking.
  """
  def create_booking_order_for_guest(booking_id, guest_id, is_service_order \\ false) do
    {:ok, order} =
      create_order(%{
        "booking_id" => booking_id,
        "guest_id" => guest_id,
        "status" => "open",
        "is_service_order" => is_service_order
      })

    {:ok, get_order!(order.id)}
  end

  @doc """
  Returns the list of orders.
  """
  def list_orders do
    orders =
      Order
      |> where([o], is_nil(o.deleted_at))
      |> preload([:guest, booking: :guest, order_items: [], payments: []])
      |> order_by([o], desc: o.inserted_at)
      |> Repo.all()

    # Filter out deleted order items from each order
    Enum.map(orders, fn order ->
      order_items = Enum.reject(order.order_items, & &1.deleted_at)
      %{order | order_items: order_items}
    end)
  end

  @doc """
  Returns paginated, filtered, and sorted orders with Flop.
  """
  def list_orders_with_flop(params \\ %{}) do
    # Extract and handle date, guest_name, and payment_method filters separately
    {date_filters, params_without_dates} = extract_date_filters(params)
    {guest_name_filter, params_without_guest} = extract_guest_name_filter(params_without_dates)
    {payment_method_filter, other_params} = extract_payment_method_filter(params_without_guest)

    query =
      Order
      |> where([o], is_nil(o.deleted_at))
      |> apply_date_filters(date_filters)
      |> apply_guest_name_filter(guest_name_filter)
      |> apply_payment_method_filter(payment_method_filter)
      |> preload([:guest, booking: :guest, order_items: [], payments: []])

    Flop.validate_and_run(query, other_params, for: Order)
  end

  def sum_orders_total(params \\ %{}) do
    {date_filters, params_without_dates} = extract_date_filters(params)
    {guest_name_filter, params_without_guest} = extract_guest_name_filter(params_without_dates)
    {payment_method_filter, other_params} = extract_payment_method_filter(params_without_guest)

    filters = other_params["filters"] || %{}

    result =
      Order
      |> where([o], is_nil(o.deleted_at))
      |> apply_date_filters(date_filters)
      |> apply_guest_name_filter(guest_name_filter)
      |> apply_payment_method_filter(payment_method_filter)
      |> apply_simple_flop_filters(filters)
      |> select([o], sum(o.total_amount))
      |> Repo.one()

    result || Decimal.new(0)
  end

  defp extract_date_filters(params) do
    filters = params["filters"] || %{}

    {date_filters, other_filters} =
      filters
      |> Enum.split_with(fn {_idx, filter} ->
        filter["field"] == "inserted_at"
      end)

    date_filters_map =
      Enum.reduce(date_filters, %{}, fn {_idx, filter}, acc ->
        case {filter["op"], filter["value"]} do
          {">=", value} when value != nil and value != "" ->
            Map.put(acc, :from, value)

          {"<=", value} when value != nil and value != "" ->
            Map.put(acc, :to, value)

          _ ->
            acc
        end
      end)

    other_params = Map.put(params, "filters", Map.new(other_filters))

    {date_filters_map, other_params}
  end

  defp extract_guest_name_filter(params) do
    filters = params["filters"] || %{}

    {guest_name_filters, other_filters} =
      filters
      |> Enum.split_with(fn {_idx, filter} ->
        filter["field"] == "guest_name"
      end)

    guest_name =
      case guest_name_filters do
        [{_idx, filter}] when is_map(filter) ->
          case filter["value"] do
            value when value != nil and value != "" -> value
            _ -> nil
          end

        _ ->
          nil
      end

    other_params = Map.put(params, "filters", Map.new(other_filters))

    {guest_name, other_params}
  end

  defp apply_date_filters(query, date_filters) when date_filters == %{}, do: query

  defp apply_date_filters(query, date_filters) do
    query
    |> apply_date_from_filter(Map.get(date_filters, :from))
    |> apply_date_to_filter(Map.get(date_filters, :to))
  end

  defp apply_date_from_filter(query, nil), do: query

  defp apply_date_from_filter(query, date_string) do
    case Date.from_iso8601(date_string) do
      {:ok, date} ->
        datetime = DateTime.new!(date, ~T[00:00:00])
        where(query, [o], o.inserted_at >= ^datetime)

      _ ->
        query
    end
  end

  defp apply_date_to_filter(query, nil), do: query

  defp apply_date_to_filter(query, date_string) do
    case Date.from_iso8601(date_string) do
      {:ok, date} ->
        datetime = DateTime.new!(date, ~T[23:59:59])
        where(query, [o], o.inserted_at <= ^datetime)

      _ ->
        query
    end
  end

  defp apply_guest_name_filter(query, nil), do: query

  defp apply_guest_name_filter(query, guest_name) do
    pattern = "%#{guest_name}%"

    query
    |> join(:left, [o], b in assoc(o, :booking))
    |> join(:left, [o, b], g in assoc(b, :guest))
    |> where([o, b, g], ilike(g.name, ^pattern))
  end

  defp extract_payment_method_filter(params) do
    filters = params["filters"] || %{}

    {pm_filters, other_filters} =
      filters
      |> Enum.split_with(fn {_idx, filter} ->
        filter["field"] == "payment_method"
      end)

    payment_method =
      case pm_filters do
        [{_idx, filter}] when is_map(filter) ->
          case filter["value"] do
            value when value != nil and value != "" -> value
            _ -> nil
          end

        _ ->
          nil
      end

    other_params = Map.put(params, "filters", Map.new(other_filters))

    {payment_method, other_params}
  end

  defp apply_payment_method_filter(query, nil), do: query

  defp apply_payment_method_filter(query, payment_method) do
    payment_ids_subquery =
      from(p in Payment,
        where: p.payment_method == ^payment_method and is_nil(p.deleted_at),
        select: p.order_id,
        distinct: true
      )

    where(query, [o], o.id in subquery(payment_ids_subquery))
  end

  defp apply_simple_flop_filters(query, filters) when map_size(filters) == 0, do: query

  defp apply_simple_flop_filters(query, filters) do
    Enum.reduce(filters, query, fn {_idx, filter}, q ->
      field = filter["field"]
      op = filter["op"]
      value = filter["value"]

      cond do
        field == "status" and op == "==" and value not in [nil, ""] ->
          where(q, [o], o.status == ^value)

        field == "order_number" and value not in [nil, ""] ->
          pattern = "%#{value}%"
          where(q, [o], ilike(o.order_number, ^pattern))

        field == "name" and value not in [nil, ""] ->
          pattern = "%#{value}%"
          where(q, [o], ilike(o.name, ^pattern))

        true ->
          q
      end
    end)
  end

  @doc """
  Gets a single order.
  """
  def get_order!(id) do
    order =
      Order
      |> where([o], is_nil(o.deleted_at))
      |> preload([:guest, booking: :guest, order_items: :product, payments: []])
      |> Repo.get!(id)

    # Filter out deleted order items
    order_items = Enum.reject(order.order_items, & &1.deleted_at)
    %{order | order_items: order_items}
  end

  @doc """
  Creates an order.
  """
  def create_order(attrs \\ %{}) do
    attrs = Map.put_new(attrs, "order_number", generate_order_number())

    %Order{}
    |> Order.changeset(attrs)
    |> assign_account_stamp()
    |> Repo.insert()
  end

  @doc """
  Creates a standalone order without a guest or booking.
  """
  def create_standalone_order(attrs \\ %{}) do
    attrs =
      attrs
      |> Map.put_new("order_number", generate_order_number())
      |> Map.put_new("status", "open")

    %Order{}
    |> Order.changeset(attrs)
    |> assign_account_stamp()
    |> Repo.insert()
  end

  @doc """
  Gets the display name for an order (guest name or order name).
  """
  def get_order_display_name(%Order{} = order) do
    cond do
      order.guest && order.guest.name -> order.guest.name
      order.name && order.name != "" -> order.name
      true -> "Unknown"
    end
  end

  @doc """
  Updates an order.
  """
  def update_order(%Order{} = order, attrs) do
    order
    |> Order.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Toggles an order between service and standard mode.
  Can only convert unpaid orders.
  """
  def toggle_service_order(%Order{} = order) do
    if order.status == "paid" do
      {:error, :cannot_convert_paid_order}
    else
      update_order(order, %{"is_service_order" => !order.is_service_order})
    end
  end

  @doc """
  Deletes an order (soft delete).
  """
  def delete_order(%Order{} = order) do
    order
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Soft deletes an open order that has no items or payments and a zero total.
  """
  def delete_empty_order(%Order{id: order_id}) do
    Repo.transaction(fn ->
      order =
        Order
        |> where([o], o.id == ^order_id and is_nil(o.deleted_at))
        |> lock("FOR UPDATE")
        |> Repo.one()

      if deletable_empty_order?(order) do
        order
        |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
        |> Repo.update()
        |> case do
          {:ok, deleted_order} -> deleted_order
          {:error, changeset} -> Repo.rollback(changeset)
        end
      else
        Repo.rollback(:order_not_empty_or_not_deletable)
      end
    end)
  end

  defp deletable_empty_order?(%Order{} = order) do
    order.status == "open" and Decimal.equal?(order.total_amount, Decimal.new("0")) and
      not Repo.exists?(
        from i in OrderItem,
          where: i.order_id == ^order.id and is_nil(i.deleted_at)
      ) and
      not Repo.exists?(
        from p in Payment,
          where: p.order_id == ^order.id and is_nil(p.deleted_at)
      )
  end

  defp deletable_empty_order?(_), do: false

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking order changes.
  """
  def change_order(%Order{} = order, attrs \\ %{}) do
    Order.changeset(order, attrs)
  end

  @doc """
  Generates a unique order number.
  """
  def generate_order_number do
    date = Date.utc_today()
    date_str = Calendar.strftime(date, "%Y%m%d")
    random = :rand.uniform(9999) |> Integer.to_string() |> String.pad_leading(4, "0")
    "ORD-#{date_str}-#{random}"
  end

  ## Order Items

  @doc """
  Returns the most popular products based on order frequency.
  """
  def get_popular_products(limit \\ 20) do
    # Get product IDs with their order counts
    product_ids_with_counts =
      OrderItem
      |> where([oi], is_nil(oi.deleted_at))
      |> group_by([oi], oi.product_id)
      |> select([oi], {oi.product_id, count(oi.id)})
      |> order_by([oi], desc: count(oi.id))
      |> limit(^limit)
      |> Repo.all()
      |> Enum.map(fn {product_id, _count} -> product_id end)

    # Fetch the actual products maintaining the order
    products = Catalog.list_products()

    product_ids_with_counts
    |> Enum.map(fn product_id ->
      Enum.find(products, fn p -> p.id == product_id end)
    end)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  Creates an order item with price from current pricelist.
  """
  def create_order_item(attrs \\ %{}) do
    product_id = Map.get(attrs, "product_id") || Map.get(attrs, :product_id)

    attrs =
      Map.drop(attrs, ["unit_price", :unit_price, "vat_rate", :vat_rate, "subtotal", :subtotal])

    attrs =
      if product_id do
        quantity =
          case Map.get(attrs, "quantity") do
            q when is_binary(q) -> String.to_integer(q)
            q when is_integer(q) -> q
            _ -> 1
          end

        unit_amount =
          case Map.get(attrs, "unit_amount") do
            nil -> nil
            "" -> nil
            ua when is_binary(ua) -> Decimal.new(ua)
            ua -> Decimal.new(to_string(ua))
          end

        # Get price for the specific unit amount if available
        price_result =
          if unit_amount do
            Catalog.get_price_for_product(product_id, unit_amount)
          else
            pricelist = Catalog.get_active_pricelist_for_product(product_id)

            if pricelist && pricelist.price do
              {:ok, pricelist.price, pricelist.vat_rate, pricelist}
            else
              {:error, :no_active_pricelist}
            end
          end

        case price_result do
          {:ok, unit_price, vat_rate, _pricelist} ->
            subtotal = Decimal.mult(unit_price, quantity)

            attrs
            |> Map.put("unit_price", unit_price)
            |> Map.put("vat_rate", vat_rate)
            |> Map.put("subtotal", subtotal)
            |> Map.put("unit_amount", unit_amount)

          {:error, _reason} ->
            # No price found - attrs remain unchanged and validation will fail
            attrs
        end
      else
        attrs
      end

    Repo.transaction(fn ->
      case %OrderItem{} |> OrderItem.changeset(attrs) |> Repo.insert() do
        {:ok, item} ->
          Inventory.record_bar_stock_sale(item)
          item

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Deletes an order item (soft delete).
  """
  def delete_order_item(%OrderItem{} = order_item) do
    Repo.transaction(fn ->
      case order_item
           |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
           |> Repo.update() do
        {:ok, deleted_item} ->
          Inventory.reverse_bar_stock_sale(order_item)
          deleted_item

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Updates an order item and recalculates the subtotal.
  """
  def update_order_item(%OrderItem{} = order_item, attrs) do
    changeset = OrderItem.changeset(order_item, attrs)

    # Recalculate the subtotal whenever either part of its calculation changes.
    changeset =
      if Ecto.Changeset.changed?(changeset, :quantity) or
           Ecto.Changeset.changed?(changeset, :unit_price) do
        quantity = Ecto.Changeset.get_field(changeset, :quantity)
        unit_price = Ecto.Changeset.get_field(changeset, :unit_price)
        subtotal = Decimal.mult(Decimal.new(quantity), unit_price)
        Ecto.Changeset.put_change(changeset, :subtotal, subtotal)
      else
        changeset
      end

    Repo.transaction(fn ->
      case Repo.update(changeset) do
        {:ok, updated_item} ->
          Inventory.sync_bar_stock_order_item(order_item, updated_item)
          updated_item

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Calculates the order total from active items, discount, and tips.
  """
  def calculate_order_total(%Order{} = order) do
    order = Repo.preload(order, :order_items, force: true)

    items_total =
      order.order_items
      |> Enum.filter(&is_nil(&1.deleted_at))
      |> Enum.reduce(Decimal.new("0"), fn item, acc ->
        Decimal.add(acc, item.subtotal)
      end)

    discount = order.discount_amount || Decimal.new("0")
    total = Decimal.sub(items_total, discount)
    total = if Decimal.lt?(total, 0), do: Decimal.new("0"), else: total
    Decimal.add(total, order.tips_amount || Decimal.new("0"))
  end

  @doc """
  Recalculates and persists an order total, then synchronizes its payment status.
  """
  def recalculate_order_total(%Order{} = order) do
    total = calculate_order_total(order)

    Repo.transaction(fn ->
      case order |> Ecto.Changeset.change(total_amount: total) |> Repo.update() do
        {:ok, %Order{status: "cancelled"} = updated_order} ->
          updated_order

        {:ok, updated_order} ->
          case update_order_payment_status(updated_order.id) do
            {:ok, order} -> order
            {:error, changeset} -> Repo.rollback(changeset)
          end

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  @doc "Receipt date and time from the latest active payment; unpaid previews use order creation."
  def receipt_dates(order, payments) do
    payment =
      payments
      |> Enum.reject(& &1.deleted_at)
      |> Enum.max_by(
        &{Date.to_gregorian_days(&1.payment_date), DateTime.to_unix(&1.inserted_at), &1.id},
        fn -> nil end
      )

    if payment do
      %{date: payment.payment_date, time: CozyCheckout.LocalClock.datetime(payment.inserted_at)}
    else
      local = CozyCheckout.LocalClock.datetime(order.inserted_at)
      %{date: NaiveDateTime.to_date(local), time: local}
    end
  end

  ## Payments

  @doc """
  Returns the list of payments for an order.
  """
  def list_payments_for_order(order_id) do
    Payment
    |> where([p], p.order_id == ^order_id)
    |> where([p], is_nil(p.deleted_at))
    |> order_by([p], desc: p.payment_date)
    |> Repo.all()
  end

  @doc """
  Generates a unique invoice number for a payment.
  Format: PAY-YYYYMMDD-NNNN
  """
  def generate_invoice_number do
    date_part = Date.utc_today() |> Calendar.strftime("%Y%m%d")

    # Get the count of payments created today
    count =
      Payment
      |> where([p], fragment("DATE(?)", p.inserted_at) == ^Date.utc_today())
      |> Repo.aggregate(:count, :id)

    sequence = String.pad_leading("#{count + 1}", 4, "0")
    "PAY-#{date_part}-#{sequence}"
  end

  @doc """
  Creates a payment and updates order status.
  Enqueues an Abra sync job when the order transitions to "paid".
  """
  def create_payment(attrs \\ %{}) do
    case Repo.transaction(fn -> create_payment_and_update_status(attrs) end) do
      {:ok, {payment, order}} ->
        maybe_enqueue_abra_sync(order)
        {:ok, payment}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Updates an order and records its payment atomically.
  """
  def create_payment_with_order_update(%Order{} = order, order_attrs, payment_attrs) do
    case Repo.transaction(fn ->
           case update_order(order, order_attrs) do
             {:ok, _updated_order} -> create_payment_and_update_status(payment_attrs)
             {:error, changeset} -> Repo.rollback(changeset)
           end
         end) do
      {:ok, {payment, updated_order}} ->
        maybe_enqueue_abra_sync(updated_order)
        {:ok, payment}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp create_payment_and_update_status(attrs) do
    attrs =
      if Map.has_key?(attrs, "invoice_number") or Map.has_key?(attrs, :invoice_number) do
        attrs
      else
        Repo.query!("SELECT pg_advisory_xact_lock(73829104)")
        Map.put(attrs, "invoice_number", generate_invoice_number())
      end

    with {:ok, payment} <- do_create_payment(attrs),
         {:ok, order} <- update_order_payment_status(payment.order_id) do
      {payment, order}
    else
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp maybe_enqueue_abra_sync(%Order{status: "paid", id: order_id}) do
    %{order_id: order_id}
    |> AbraSyncWorker.new()
    |> Oban.insert()
  end

  defp maybe_enqueue_abra_sync(_order), do: :ok

  defp do_create_payment(attrs) do
    changeset = Payment.changeset(%Payment{}, attrs)

    if changeset.valid? do
      order_id = Ecto.Changeset.get_field(changeset, :order_id)

      case Repo.one(from(o in Order, where: o.id == ^order_id, lock: "FOR UPDATE")) do
        %Order{status: "cancelled"} ->
          {:error, Ecto.Changeset.add_error(changeset, :order_id, "is cancelled")}

        %Order{} = order ->
          total_paid =
            order.id
            |> list_payments_for_order()
            |> Enum.reduce(Decimal.new("0"), fn payment, total ->
              Decimal.add(total, payment.amount)
            end)

          remaining = Decimal.sub(order.total_amount, total_paid)
          amount = Ecto.Changeset.get_field(changeset, :amount)

          if Decimal.gt?(amount, remaining) do
            {:error,
             Ecto.Changeset.add_error(changeset, :amount, "exceeds the remaining balance")}
          else
            Repo.insert(changeset)
          end

        nil ->
          Repo.insert(changeset)
      end
    else
      {:error, changeset}
    end
  end

  @doc """
  Deletes a payment (soft delete) and updates order status.
  """
  def delete_payment(%Payment{} = payment) do
    case Repo.transaction(fn ->
           with {:ok, payment} <- do_delete_payment(payment),
                {:ok, _order} <- update_order_payment_status(payment.order_id) do
             payment
           else
             {:error, changeset} -> Repo.rollback(changeset)
           end
         end) do
      {:ok, payment} -> {:ok, payment}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp do_delete_payment(payment) do
    payment
    |> Ecto.Changeset.change(deleted_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Updates order status based on payments.
  """
  def update_order_payment_status(order_id) do
    order = get_order!(order_id)
    payments = list_payments_for_order(order_id)

    total_paid =
      payments
      |> Enum.reduce(Decimal.new("0"), fn payment, acc ->
        Decimal.add(acc, payment.amount)
      end)

    status =
      cond do
        Decimal.eq?(total_paid, 0) -> "open"
        Decimal.gte?(total_paid, order.total_amount) -> "paid"
        true -> "partially_paid"
      end

    order
    |> Ecto.Changeset.change(status: status)
    |> Repo.update()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking payment changes.
  """
  def change_payment(%Payment{} = payment, attrs \\ %{}) do
    Payment.changeset(payment, attrs)
  end

  ## POHODA Export

  @doc """
  Lists orders with preloaded associations for POHODA export.
  """
  def list_orders_for_pohoda_export(order_ids) do
    from(o in Order,
      where: o.id in ^order_ids,
      where: o.status == "paid",
      where: is_nil(o.deleted_at),
      preload: [:guest, booking: :guest, order_items: :product, payments: []]
    )
    |> Repo.all()
    |> Enum.map(fn order ->
      order_items = Enum.reject(order.order_items, & &1.deleted_at)
      %{order | order_items: order_items}
    end)
  end

  @doc """
  Lists paid orders within a date range for POHODA export.
  """
  def list_paid_orders_by_date(date_from, date_to) do
    from(o in Order,
      where: o.status == "paid",
      where: is_nil(o.deleted_at),
      where: o.inserted_at >= ^date_from,
      where: o.inserted_at <= ^date_to,
      preload: [:guest, booking: :guest, order_items: :product, payments: []],
      order_by: [asc: o.inserted_at]
    )
    |> Repo.all()
    |> Enum.map(fn order ->
      order_items = Enum.reject(order.order_items, & &1.deleted_at)
      %{order | order_items: order_items}
    end)
  end

  ## ABRA Flexi Sync

  @doc """
  Loads an order with all associations needed for ABRA Flexi invoice building.
  """
  def get_order_for_abra_sync!(order_id) do
    order =
      Order
      |> where([o], is_nil(o.deleted_at))
      |> preload([:guest, booking: :guest, order_items: :product, payments: []])
      |> Repo.get!(order_id)

    order_items = Enum.reject(order.order_items, & &1.deleted_at)
    %{order | order_items: order_items}
  end

  @doc """
  Marks an order as successfully synced to ABRA Flexi.
  """
  def mark_order_abra_synced(%Order{} = order, abra_id) do
    order
    |> Ecto.Changeset.change(
      abra_sync_status: "synced",
      abra_document_id: abra_id,
      abra_synced_at: DateTime.utc_now() |> DateTime.truncate(:second),
      abra_sync_error: nil
    )
    |> Repo.update()
  end

  @doc """
  Marks an order sync as failed with the error reason.
  """
  def mark_order_abra_failed(order_id, reason) when is_binary(order_id) do
    order = Repo.get!(Order, order_id)
    mark_order_abra_failed(order, reason)
  end

  def mark_order_abra_failed(%Order{} = order, reason) do
    order
    |> Ecto.Changeset.change(
      abra_sync_status: "failed",
      abra_sync_error: to_string(reason)
    )
    |> Repo.update()
  end

  @doc """
  Increments the Abra sync attempt counter on an order.
  """
  def increment_abra_sync_attempts(order_id) when is_binary(order_id) do
    Repo.update_all(
      from(o in Order, where: o.id == ^order_id),
      inc: [abra_sync_attempts: 1]
    )
  end

  @doc """
  Enqueues a manual Abra sync job for an order (for admin retry).
  Resets the failed status so UI reflects pending state.
  """
  def retry_abra_sync(%Order{} = order) do
    with {:ok, _} <-
           order
           |> Ecto.Changeset.change(abra_sync_status: nil, abra_sync_error: nil)
           |> Repo.update() do
      %{order_id: order.id}
      |> AbraSyncWorker.new()
      |> Oban.insert()
    end
  end

  ## Statistics

  @doc """
  Gets product sales statistics for a date range and optional status filter.
  Returns a list of maps with product details and sales metrics.
  """
  def get_product_statistics(
        date_from,
        date_to,
        status_filter \\ ["paid", "open"],
        service_filter \\ "all"
      ) do
    # Query to get aggregated order item data
    query =
      from(oi in OrderItem,
        join: o in Order,
        on: oi.order_id == o.id,
        join: p in assoc(oi, :product),
        join: c in assoc(p, :category),
        where: is_nil(oi.deleted_at),
        where: is_nil(o.deleted_at),
        where: o.status != "cancelled",
        where: o.inserted_at >= ^date_from and o.inserted_at <= ^date_to,
        group_by: [p.id, p.name, p.unit, c.id, c.name, c.order],
        select: %{
          product_id: p.id,
          product_name: p.name,
          product_unit: p.unit,
          category_id: c.id,
          category_name: c.name,
          category_order: c.order,
          total_quantity: sum(oi.quantity),
          total_amount: sum(oi.unit_amount * oi.quantity),
          total_revenue: sum(oi.subtotal),
          order_count: count(fragment("DISTINCT ?", o.id))
        }
      )

    query =
      if status_filter && status_filter != [] do
        where(query, [oi, o], o.status in ^status_filter)
      else
        query
      end

    query =
      case service_filter do
        "standard" -> where(query, [oi, o], o.is_service_order == false)
        "service" -> where(query, [oi, o], o.is_service_order == true)
        _ -> query
      end

    results = Repo.all(query)

    # Group by category and sort
    results
    |> Enum.group_by(& &1.category_id)
    |> Enum.map(fn {_category_id, products} ->
      category = hd(products)

      %{
        category_id: category.category_id,
        category_name: category.category_name,
        category_order: category.category_order || 999,
        products:
          products
          |> Enum.sort_by(& &1.product_name, :asc)
      }
    end)
    |> Enum.sort_by(& &1.category_order)
  end

  @doc """
  Gets the most popular products by quantity sold.
  """
  def get_most_popular_products(
        date_from,
        date_to,
        status_filter \\ ["paid", "open"],
        service_filter \\ "all",
        limit \\ 10
      ) do
    query =
      from(oi in OrderItem,
        join: o in Order,
        on: oi.order_id == o.id,
        join: p in assoc(oi, :product),
        join: c in assoc(p, :category),
        where: is_nil(oi.deleted_at),
        where: is_nil(o.deleted_at),
        where: o.status != "cancelled",
        where: o.inserted_at >= ^date_from and o.inserted_at <= ^date_to,
        group_by: [p.id, p.name, c.name],
        select: %{
          product_id: p.id,
          product_name: p.name,
          category_name: c.name,
          total_quantity: sum(oi.quantity)
        },
        order_by: [desc: sum(oi.quantity)],
        limit: ^limit
      )

    query =
      if status_filter && status_filter != [] do
        where(query, [oi, o], o.status in ^status_filter)
      else
        query
      end

    query =
      case service_filter do
        "standard" -> where(query, [oi, o], o.is_service_order == false)
        "service" -> where(query, [oi, o], o.is_service_order == true)
        _ -> query
      end

    Repo.all(query)
  end

  @doc """
  Gets the products with highest revenue.
  """
  def get_top_revenue_products(
        date_from,
        date_to,
        status_filter \\ ["paid", "open"],
        service_filter \\ "all",
        limit \\ 10
      ) do
    query =
      from(oi in OrderItem,
        join: o in Order,
        on: oi.order_id == o.id,
        join: p in assoc(oi, :product),
        join: c in assoc(p, :category),
        where: is_nil(oi.deleted_at),
        where: is_nil(o.deleted_at),
        where: o.status != "cancelled",
        where: o.inserted_at >= ^date_from and o.inserted_at <= ^date_to,
        group_by: [p.id, p.name, c.name],
        select: %{
          product_id: p.id,
          product_name: p.name,
          category_name: c.name,
          total_revenue: sum(oi.subtotal)
        },
        order_by: [desc: sum(oi.subtotal)],
        limit: ^limit
      )

    query =
      if status_filter && status_filter != [] do
        where(query, [oi, o], o.status in ^status_filter)
      else
        query
      end

    query =
      case service_filter do
        "standard" -> where(query, [oi, o], o.is_service_order == false)
        "service" -> where(query, [oi, o], o.is_service_order == true)
        _ -> query
      end

    Repo.all(query)
  end

  @doc """
  Order revenue over time, using the same dates, statuses and order types as the summary.
  Empty periods are filled with zero; edge periods only include the requested date range.
  """
  def get_revenue_timeline(
        date_from,
        date_to,
        status_filter \\ ["paid", "open"],
        service_filter \\ "all"
      ) do
    from_date = DateTime.to_date(date_from)
    to_date = DateTime.to_date(date_to)
    days = Date.diff(to_date, from_date)

    interval =
      cond do
        days <= 45 -> "day"
        days <= 180 -> "week"
        true -> "month"
      end

    query =
      from(o in Order,
        where: is_nil(o.deleted_at) and o.status != "cancelled",
        where: o.inserted_at >= ^date_from and o.inserted_at <= ^date_to,
        group_by: selected_as(:period),
        select:
          {selected_as(
             type(fragment("date_trunc(?, ?)", ^interval, o.inserted_at), :date),
             :period
           ), sum(o.total_amount)}
      )

    query =
      if status_filter && status_filter != [],
        do: where(query, [o], o.status in ^status_filter),
        else: query

    query =
      case service_filter do
        "standard" -> where(query, [o], o.is_service_order == false)
        "service" -> where(query, [o], o.is_service_order == true)
        _ -> query
      end

    totals = Map.new(Repo.all(query))

    points =
      period_start(from_date, interval)
      |> Stream.iterate(&next_period(&1, interval))
      |> Enum.take_while(&(Date.compare(&1, to_date) != :gt))
      |> Enum.map(fn date ->
        first = if Date.compare(date, from_date) == :lt, do: from_date, else: date
        last = Date.add(next_period(date, interval), -1)
        last = if Date.compare(last, to_date) == :gt, do: to_date, else: last
        %{date: date, from: first, to: last, value: Map.get(totals, date) || Decimal.new(0)}
      end)

    %{interval: interval, points: points}
  end

  defp period_start(date, "day"), do: date
  defp period_start(date, "week"), do: Date.beginning_of_week(date)
  defp period_start(date, "month"), do: Date.beginning_of_month(date)
  defp next_period(date, "day"), do: Date.add(date, 1)
  defp next_period(date, "week"), do: Date.add(date, 7)
  defp next_period(date, "month"), do: Date.shift(date, month: 1)

  @doc """
  Gets overall statistics for a date range.
  """
  def get_overall_statistics(
        date_from,
        date_to,
        status_filter \\ ["paid", "open"],
        service_filter \\ "all"
      ) do
    query =
      from(o in Order,
        where: is_nil(o.deleted_at),
        where: o.status != "cancelled",
        where: o.inserted_at >= ^date_from and o.inserted_at <= ^date_to,
        select: %{
          total_orders: count(o.id),
          total_revenue: sum(o.total_amount)
        }
      )

    query =
      if status_filter && status_filter != [] do
        where(query, [o], o.status in ^status_filter)
      else
        query
      end

    query =
      case service_filter do
        "standard" -> where(query, [o], o.is_service_order == false)
        "service" -> where(query, [o], o.is_service_order == true)
        _ -> query
      end

    Repo.one(query) || %{total_orders: 0, total_revenue: Decimal.new("0")}
  end
end
