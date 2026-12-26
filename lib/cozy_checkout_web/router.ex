defmodule CozyCheckoutWeb.Router do
  use CozyCheckoutWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {CozyCheckoutWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :calendar do
    plug :accepts, ["html", "ics"]
  end

  pipeline :admin_auth do
    plug CozyCheckoutWeb.AdminAuth
  end

  scope "/", CozyCheckoutWeb do
    pipe_through :calendar

    get "/calendar/bookings.ics", BookingCalendarController, :index
  end

  scope "/", CozyCheckoutWeb do
    pipe_through :browser

    get "/product-images/:id/:version/:kind", ProductImageController, :show
    live "/", PosLive.GuestSelection
  end

  scope "/admin", CozyCheckoutWeb do
    pipe_through :browser

    get "/lock", AdminSessionController, :lock
    live "/login", AdminLoginLive
    post "/login", AdminSessionController, :create
    post "/logout", AdminSessionController, :delete
  end

  # Admin section - CRUD interfaces for managing the system
  scope "/admin", CozyCheckoutWeb do
    pipe_through [:browser, :admin_auth]

    get "/product-images/:id/:version/:kind", ProductImageController, :admin
    get "/product-cards", ProductCardController, :show
    get "/products/:id/card/:format", ProductCardController, :show

    get "/incoming-documents/:id/original", IncomingDocumentController, :show
    get "/incoming-documents/:id/draft.xml", IncomingDocumentController, :xml
    get "/billing/documents/:id/pdf", BillingDocumentController, :show
    get "/correspondence/attachments/:id", MailAttachmentController, :show
    get "/kitchen-costs/imports/:id/original", KitchenPriceImportController, :show
    get "/kitchen-shopping/lists/:id/pdf", ShoppingPrintController, :saved
    get "/kitchen-shopping/pdf", ShoppingPrintController, :show
    get "/recipes/:id/pdf", RecipePrintController, :show

    # A disconnected snapshot with its own assets: printing must not mutate the
    # live workspace or switch its stylesheet between screen and print media.
    live_session :shopping_print,
      on_mount: [{CozyCheckoutWeb.AdminAuth, :ensure_admin}],
      root_layout: {CozyCheckoutWeb.Layouts, :shopping_print},
      layout: false do
      live "/kitchen-shopping/print", ShoppingLive.Index, :print
    end

    import Phoenix.LiveDashboard.Router

    live_dashboard "/system",
      metrics: CozyCheckoutWeb.Telemetry,
      additional_pages: [oban: {Oban.LiveDashboard, oban: Oban}]

    live_session :admin,
      on_mount: [{CozyCheckoutWeb.AdminAuth, :ensure_admin}, CozyCheckoutWeb.AdminNavigation],
      layout: {CozyCheckoutWeb.Layouts, :admin} do
      live "/incoming-document-batches", IncomingDocumentBatchesLive, :index
      live "/incoming-document-batches/new", IncomingDocumentBatchesLive, :new
      live "/incoming-document-batches/:id", IncomingDocumentBatchesLive, :show

      live "/incoming-document-batches/:batch_id/review/:id",
           IncomingDocumentFormLive,
           :batch_review

      live "/incoming-document-form", IncomingDocumentFormLive, :new
      live "/incoming-document-form/:id", IncomingDocumentFormLive, :edit
      live "/incoming-documents", IncomingDocumentBatchesLive, :index
      live "/incoming-documents/all", IncomingDocumentFormLive, :index
      live "/incoming-documents/:id", IncomingDocumentFormLive, :edit
      live "/", DashboardLive
      live "/adventure", AdventureLive.Index, :index
      live "/adventure/quests", AdventureLive.Index, :quests
      live "/adventure/settings", AdventureLive.Index, :settings
      live "/billing/settings", BillingLive.Settings
      live "/billing/transfers", BillingLive.Transfers
      live "/billing/bank", BillingLive.Bank
      live "/billing/documents/:id", BillingLive.Documents, :show
      live "/billing", BillingLive.Documents, :index
      live "/accommodation-prices", BillingLive.Seasons
      live "/bookings/:booking_id/billing", BillingLive.Booking

      # Categories
      live "/categories", CategoryLive.Index, :index
      live "/categories/new", CategoryLive.Index, :new
      live "/categories/:id/edit", CategoryLive.Index, :edit

      # Products
      live "/products", ProductLive.Index, :index
      live "/products/new", ProductLive.Index, :new
      live "/products/:id/edit", ProductLive.Index, :edit
      live "/products/:id/image", ProductLive.Image
      live "/pos-shortcuts", PosShortcutLive.Index, :index
      live "/pos-shortcuts/new", PosShortcutLive.Index, :new
      live "/pos-shortcuts/:id/edit", PosShortcutLive.Index, :edit

      # Pricelists
      live "/pricelists", PricelistLive.Index, :index
      live "/pricelists/new", PricelistLive.Index, :new
      live "/pricelists/:id/edit", PricelistLive.Index, :edit
      live "/pricelists/management", PricelistLive.Management
      live "/pricelists/print", PricelistLive.Printable

      # Purchase Orders
      live "/purchase_orders", PurchaseOrderLive.Index, :index
      live "/purchase_orders/new", PurchaseOrderLive.Index, :new
      live "/purchase_orders/:id/edit", PurchaseOrderLive.Index, :edit
      live "/purchase_orders/:id", PurchaseOrderLive.Show

      # Stock Overview
      live "/stock", StockOverviewLive.Index
      live "/stock/restock", StockRestockLive
      live "/bar-stock", BarStockLive

      # Stock Adjustments
      live "/stock-adjustments", StockAdjustmentLive.Index, :index
      live "/stock-adjustments/new", StockAdjustmentLive.Index, :new
      live "/stock-adjustments/:id/edit", StockAdjustmentLive.Index, :edit

      # Inventory Reports
      live "/inventory-reports", InventoryReportsLive.Index

      # Guests
      live "/guests", GuestLive.Index, :index
      live "/guests/new", GuestLive.Index, :new
      live "/guests/:id/edit", GuestLive.Index, :edit

      # Rooms
      live "/rooms", RoomLive.Index, :index
      live "/rooms/new", RoomLive.Index, :new
      live "/rooms/:id/edit", RoomLive.Index, :edit

      # Bookings
      live "/bookings", BookingLive.Index, :index
      live "/bookings/new", BookingLive.Index, :new
      live "/correspondence/bookings/:token", MailBookingLive, :new
      live "/correspondence/messages/:message_id", MailSourceLive, :show
      live "/bookings/occupancy", BookingLive.Occupancy
      live "/bookings/calendar", BookingLive.Calendar
      live "/bookings/timeline", BookingLive.Timeline
      live "/correspondence/signature", MailSignatureLive
      live "/correspondence", CorrespondenceLive
      live "/emails", GuestEmailLive.Index
      live "/bookings/:id", BookingLive.Show
      live "/bookings/:id/edit", BookingLive.Index, :edit
      live "/bookings/:booking_id/guests", BookingLive.ManageGuests
      live "/bookings/:booking_id/menu", BookingLive.Menu

      # Orders
      live "/orders", OrderLive.Index, :index
      live "/orders/new", OrderLive.New
      live "/orders/:id/edit", OrderLive.Edit
      live "/orders/:id", OrderLive.Show
      live "/orders/:id/receipt", OrderLive.Receipt

      # Payments
      live "/payments", PaymentLive.Index, :index
      live "/payments/new", PaymentLive.New

      # Economy Management
      live "/economy", EconomyLive.Index
      live "/economics", EconomicsLive.Index
      live "/economics/settings", EconomicsLive.Settings
      live "/economics/costs", EconomicsLive.Costs
      live "/economics/accounts/:account", EconomicsLive.Detail

      # Statistics
      live "/statistics", StatisticsLive.Index

      # POHODA Export
      live "/pohoda-export", PohodaExportLive.Index, :index

      # iCal Import
      live "/ical-import", IcalImportLive.Index, :index

      live "/freezer", FreezerLive.Index

      live "/kitchen-shopping/lists", ShoppingListsLive.Index, :index
      live "/kitchen-shopping/lists/:id", ShoppingListsLive.Show, :show
      live "/kitchen-shopping", ShoppingLive.Index, :index
      live "/kitchen-costs", KitchenCostsLive.Index, :index
      live "/kitchen-costs/new", KitchenCostsLive.Index, :new
      live "/kitchen-costs/imports/:id", KitchenCostsLive.Index, :review
      live "/kitchen-costs/prices", KitchenCostsLive.Prices, :index
      live "/kitchen-costs/reports", KitchenCostsLive.Reports, :index
      live "/kitchen-costs/reports/:id", KitchenCostsLive.Reports, :show
      live "/kitchen-costs/:id/edit", KitchenCostsLive.Index, :edit
      live "/kitchen-costs/:id", KitchenCostsLive.Index, :show

      # Kitchen recipes and ingredients
      live "/recipes", RecipeLive.Index, :index
      live "/recipes/new", RecipeLive.Index, :new
      live "/recipes/menu/:kind/:item_id", RecipeLive.Links
      live "/recipes/:id/procedure", RecipeLive.Procedure
      live "/recipes/:id/costs", RecipeLive.Costs
      live "/recipes/:id/cook", RecipeLive.Cook
      live "/cooking/menu/:item_id", RecipeLive.Cook
      live "/cooking/:session_id", RecipeLive.Cook
      live "/recipes/:id/edit", RecipeLive.Index, :edit
      live "/recipes/:id", RecipeLive.Show
      live "/ingredient-categories", RecipeLive.Categories, :index
      live "/ingredient-categories/new", RecipeLive.Categories, :new
      live "/ingredient-categories/:id/edit", RecipeLive.Categories, :edit
      live "/ingredients", RecipeLive.Ingredients, :index
      live "/ingredients/new", RecipeLive.Ingredients, :new
      live "/ingredients/:id/edit", RecipeLive.Ingredients, :edit

      # Meal Planner
      live "/meal-planner/portion-settings", RecipeLive.Settings
      live "/meal-planner", MealPlannerLive.Index
      live "/meal-planner/print", MealPlannerLive.Print
      live "/meal-planner/variants", MealPlannerLive.Variants, :index
      live "/meal-planner/variants/new", MealPlannerLive.Variants, :new
      live "/meal-planner/variants/:id/edit", MealPlannerLive.Variants, :edit
    end
  end

  scope "/pos", CozyCheckoutWeb do
    pipe_through :browser

    live "/orders/:id/receipt", OrderLive.Receipt
  end

  # Point of Sale (POS) - Touch-friendly interface for bar staff
  scope "/pos", CozyCheckoutWeb.PosLive do
    pipe_through :browser

    live "/", GuestSelection
    live "/bookings/:booking_id/orders", OrderSelection
    live "/orders/:id", OrderManagement
  end

  # Other scopes may use custom stacks.
  # scope "/api", CozyCheckoutWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:cozy_checkout, :dev_routes) do
    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
