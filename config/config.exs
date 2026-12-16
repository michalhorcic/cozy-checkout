# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :cozy_checkout,
  ecto_repos: [CozyCheckout.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configures the endpoint
config :cozy_checkout, CozyCheckoutWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: CozyCheckoutWeb.ErrorHTML, json: CozyCheckoutWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: CozyCheckout.PubSub,
  live_view: [signing_salt: "P9lJliu/"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :cozy_checkout, CozyCheckout.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  cozy_checkout: [
    args:
      ~w(js/app.js js/shopping_print.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.7",
  cozy_checkout: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Configure Flop
config :flop, repo: CozyCheckout.Repo

# POHODA Export Configuration
config :cozy_checkout,
  # Your company ICO (tax ID) - CHANGE THIS
  pohoda_ico: "23741457",
  # Default accounting account in POHODA - CHANGE THIS
  pohoda_default_account: "1",
  # Bank account for QR code payments - CHANGE THIS
  bank_account: "2903322739/2010"

# Oban background job processing
config :cozy_checkout, Oban,
  repo: CozyCheckout.Repo,
  queues: [
    abra_sync: 3,
    abra_pdf: 1,
    booking_emails: 5,
    mailbox_sync: 2,
    mailbox_replies: 2,
    mailbox_deletions: 1,
    billing: 2,
    incoming_extraction: 2,
    kitchen_prices: 1,
    recipe_ai: 1,
    economics_sync: 1,
    product_images: 1,
    adventure: 1
  ],
  plugins: [
    {Oban.Plugins.Cron,
     crontab: [
       {"*/5 * * * *", CozyCheckout.Workers.MailboxPollWorker},
       {"* * * * *", CozyCheckout.Workers.ReplyReconcileWorker},
       {"* * * * *", CozyCheckout.ProductImages.ReconcileWorker},
       {"* * * * *", CozyCheckout.Workers.AbraPdfScanWorker},
       {"* * * * *", CozyCheckout.Workers.IncomingBatchReconcileWorker},
       {"* * * * *", CozyCheckout.KitchenCosts.PriceImportReconcileWorker},
       {"0 * * * *", CozyCheckout.Workers.AbraBankDownloadWorker},
       {"*/15 * * * *", CozyCheckout.Workers.AbraBankWorker},
       {"*/15 * * * *", CozyCheckout.Workers.AbraPaymentStatusWorker},
       {"0 4 * * *", CozyCheckout.Economics.SyncWorker},
       {"0 * * * *", CozyCheckout.Adventure.RecurrenceWorker}
     ]}
  ]

config :cozy_checkout,
  email_from_address: "jindrichuvdum@jindrichuvdum.cz"

# Received-document corrections must not appear in Phoenix event parameter logs.
config :phoenix, :filter_parameters, ["password", "token", "secret", "fields", "price_draft"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
