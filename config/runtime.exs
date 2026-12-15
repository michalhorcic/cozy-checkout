import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/cozy_checkout start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :cozy_checkout, CozyCheckoutWeb.Endpoint, server: true
end

if admin_pin_hash = System.get_env("ADMIN_PIN_HASH") do
  config :cozy_checkout, :admin_pin_hash, admin_pin_hash
end

config :cozy_checkout,
       :email_from_address,
       System.get_env("EMAIL_FROM_ADDRESS", "jindrichuvdum@jindrichuvdum.cz")

if config_env() == :prod do
  config :cozy_checkout, CozyCheckout.Mailer, adapter: CozyCheckout.Mail.SMTPAdapter

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :logger, level: :debug
  config :phoenix, :socket_filters, [CozyCheckoutWeb.UserSocket]

  config :cozy_checkout, CozyCheckout.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :cozy_checkout, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :cozy_checkout, CozyCheckoutWeb.Endpoint,
    url: [host: host, port: 80, scheme: "http"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    check_origin: [
      "//#{host}",
      "//localhost",
      "//cozy-server.local",
      "//127.0.0.1"
    ],
    secret_key_base: secret_key_base,
    live_view: [
      signing_salt: secret_key_base,
      # Increase timeout to prevent LiveView process cleanup
      # This works with the client-side heartbeat to keep connections alive
      timeout: :infinity
    ]

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :cozy_checkout, CozyCheckoutWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :cozy_checkout, CozyCheckoutWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :cozy_checkout, CozyCheckout.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
end

# Abra Flexi REST API integration
abra_connection = [
  base_url: System.get_env("ABRA_BASE_URL", "https://moruska.flexibee.eu"),
  company_id: System.get_env("ABRA_COMPANY_ID", "moruska_s_r_o_"),
  username: System.get_env("ABRA_USERNAME", ""),
  password: System.get_env("ABRA_PASSWORD", ""),
  cash_register_code: System.get_env("ABRA_CASH_REGISTER_CODE", "POKLADNA KČ"),
  document_series_code: System.get_env("ABRA_DOCUMENT_SERIES_CODE", "FAKTURA-BAR"),
  bank_account_code: System.get_env("ABRA_BANK_ACCOUNT_CODE", "BANKOVNÍ ÚČET")
]

config :cozy_checkout, :abra, abra_connection

# Accommodation shares the accounting connection but has independent document mapping.
accommodation_enabled_from =
  case DateTime.from_iso8601(System.get_env("ABRA_ACCOMMODATION_ENABLED_FROM", "")) do
    {:ok, datetime, _} -> datetime
    _ -> nil
  end

accommodation_connection = [
  enabled: System.get_env("ABRA_ACCOMMODATION_ENABLED", "false") == "true",
  # Accounting defaults copied from the supplied ZDD example; payments require explicit confirmation.
  tax_receipt_outside_mode: System.get_env("ABRA_ACCOMMODATION_ZDD_OUTSIDE_MODE", "sumOsv"),
  tax_receipt_type_code: System.get_env("ABRA_ACCOMMODATION_ZDD_TYPE_CODE", "ZDD"),
  tax_receipt_vat_code: System.get_env("ABRA_ACCOMMODATION_ZDD_VAT_CODE", "01-02"),
  tax_receipt_vat_report_code:
    System.get_env("ABRA_ACCOMMODATION_ZDD_VAT_REPORT_CODE", "A.4-5.AUTO"),
  tax_receipt_operation_code:
    System.get_env("ABRA_ACCOMMODATION_ZDD_OPERATION_CODE", "ZÁLOHA PŘIJATÁ"),
  tax_receipt_primary_account: System.get_env("ABRA_ACCOMMODATION_ZDD_PRIMARY_ACCOUNT", "324999"),
  tax_receipt_counter_account: System.get_env("ABRA_ACCOMMODATION_ZDD_COUNTER_ACCOUNT", "324001"),
  tax_receipt_vat12_account: System.get_env("ABRA_ACCOMMODATION_ZDD_VAT12_ACCOUNT", "343200"),
  tax_receipt_vat21_account: System.get_env("ABRA_ACCOMMODATION_ZDD_VAT21_ACCOUNT", "343100"),
  final_type_code: System.get_env("ABRA_ACCOMMODATION_FINAL_TYPE_CODE", "FAKTURA"),
  final_vat_code: System.get_env("ABRA_ACCOMMODATION_FINAL_VAT_CODE", "01-02"),
  final_vat_report_code: System.get_env("ABRA_ACCOMMODATION_FINAL_VAT_REPORT_CODE", "A.4-5.AUTO"),
  final_service_account: System.get_env("ABRA_ACCOMMODATION_FINAL_SERVICE_ACCOUNT", "602001"),
  final_fee_account: System.get_env("ABRA_ACCOMMODATION_FINAL_FEE_ACCOUNT", "345100"),
  final_outside_vat_code: System.get_env("ABRA_ACCOMMODATION_FINAL_OUTSIDE_VAT_CODE", "000U"),
  final_outside_vat_report_code:
    System.get_env("ABRA_ACCOMMODATION_FINAL_OUTSIDE_VAT_REPORT_CODE", "0.0."),
  enabled_from: accommodation_enabled_from,
  base_url: System.get_env("ABRA_ACCOMMODATION_BASE_URL", abra_connection[:base_url]),
  company_id: System.get_env("ABRA_ACCOMMODATION_COMPANY_ID", abra_connection[:company_id]),
  username: abra_connection[:username],
  password: abra_connection[:password],
  advance_type_code: System.get_env("ABRA_ACCOMMODATION_ADVANCE_TYPE_CODE", "ZÁLOHA"),
  bank_account_code: System.get_env("ABRA_ACCOMMODATION_BANK_ACCOUNT_CODE", "BANKOVNÍ ÚČET")
]

config :cozy_checkout, :abra_accommodation, accommodation_connection

config :cozy_checkout, :abra_pdf, enabled: System.get_env("ABRA_PDF_ENABLED", "false") == "true"

if booking_ical_token = System.get_env("BOOKING_ICAL_TOKEN") do
  config :cozy_checkout, :booking_ical_token, booking_ical_token
end

if chrome_executable = System.get_env("CHROME_EXECUTABLE") do
  config :cozy_checkout, :chrome_executable, chrome_executable
end

config :cozy_checkout, :adventure_enabled, System.get_env("ADVENTURE_ENABLED", "false") == "true"

# Reporting has an explicit, independent target and is disabled by default.
config :cozy_checkout, :economics,
  enabled: System.get_env("ECONOMICS_ENABLED", "false") == "true",
  base_url: System.get_env("ECONOMICS_ABRA_BASE_URL"),
  company_id: System.get_env("ECONOMICS_ABRA_COMPANY_ID"),
  username: System.get_env("ECONOMICS_ABRA_USERNAME"),
  password: System.get_env("ECONOMICS_ABRA_PASSWORD")

# Received documents share the accommodation accounting target; activation is independent.
config :cozy_checkout, :incoming_documents,
  enabled: System.get_env("INCOMING_DOCUMENTS_ENABLED", "false") == "true",
  base_url: accommodation_connection[:base_url],
  company_id: accommodation_connection[:company_id],
  username: accommodation_connection[:username],
  password: accommodation_connection[:password],
  openai_api_key: System.get_env("OPENAI_API_KEY"),
  openai_model: System.get_env("INCOMING_DOCUMENTS_OPENAI_MODEL"),
  batch_max_files: String.to_integer(System.get_env("INCOMING_DOCUMENTS_BATCH_MAX_FILES", "50"))

# Ingredient prices are independent of incoming accounting documents and ABRA.
config :cozy_checkout, :kitchen_price_imports,
  enabled: System.get_env("KITCHEN_PRICE_IMPORTS_ENABLED", "false") == "true",
  openai_api_key: System.get_env("OPENAI_API_KEY"),
  openai_model: System.get_env("KITCHEN_PRICES_OPENAI_MODEL")

# Image generation is opt-in. Upload, stored media and printing do not need OpenAI.
config :cozy_checkout, :product_images,
  enabled: System.get_env("PRODUCT_IMAGES_ENABLED", "false") == "true",
  api_key: System.get_env("OPENAI_API_KEY"),
  model: System.get_env("PRODUCT_IMAGES_OPENAI_MODEL", "gpt-image-1.5"),
  quality: System.get_env("PRODUCT_IMAGES_OPENAI_QUALITY", "medium")

# Read-only mailbox import: requires explicit folders and an initial-history boundary.
config :cozy_checkout, :mailbox_sync,
  enabled: System.get_env("MAILBOX_SYNC_ENABLED", "false") == "true",
  host: System.get_env("MAILBOX_IMAP_HOST"),
  port:
    (case Integer.parse(System.get_env("MAILBOX_IMAP_PORT", "993")) do
       {port, ""} -> port
       _ -> nil
     end),
  username: System.get_env("MAILBOX_IMAP_USERNAME"),
  password: System.get_env("MAILBOX_IMAP_PASSWORD"),
  account: System.get_env("MAILBOX_ACCOUNT_ID", "primary"),
  inbox: System.get_env("MAILBOX_INBOX_FOLDER"),
  sent: System.get_env("MAILBOX_SENT_FOLDER"),
  attachments_enabled: System.get_env("MAILBOX_ATTACHMENTS_ENABLED", "false") == "true",
  attachments_folder: System.get_env("MAILBOX_ATTACHMENTS_FOLDER"),
  attachments_storage: System.get_env("MAILBOX_ATTACHMENTS_STORAGE", "local"),
  attachments_spool_dir: System.get_env("MAILBOX_ATTACHMENTS_SPOOL_DIR"),
  since: System.get_env("MAILBOX_IMPORT_SINCE")

# Proposal window is relative to message date, independent of mailbox import history.
matching_days = fn name, default ->
  case Integer.parse(System.get_env(name, default)) do
    {days, ""} when days in 0..3650 -> days
    _ -> nil
  end
end

config :cozy_checkout, :correspondence_matching,
  days_before: matching_days.("MAILBOX_MATCH_DAYS_BEFORE", "180"),
  days_after: matching_days.("MAILBOX_MATCH_DAYS_AFTER", "30")

# Shared SMTP identity for replies, billing documents and guest emails.
config :cozy_checkout, :mailbox_smtp,
  enabled: System.get_env("MAILBOX_SMTP_ENABLED", "false") == "true",
  host: System.get_env("MAILBOX_SMTP_HOST"),
  port:
    (case Integer.parse(System.get_env("MAILBOX_SMTP_PORT", "465")) do
       {port, ""} -> port
       _ -> nil
     end),
  security: System.get_env("MAILBOX_SMTP_SECURITY", "ssl"),
  username: System.get_env("MAILBOX_SMTP_USERNAME") || System.get_env("MAILBOX_IMAP_USERNAME"),
  password: System.get_env("MAILBOX_SMTP_PASSWORD") || System.get_env("MAILBOX_IMAP_PASSWORD"),
  from: System.get_env("MAILBOX_SMTP_FROM") || System.get_env("MAILBOX_IMAP_USERNAME"),
  account: System.get_env("MAILBOX_ACCOUNT_ID", "primary")

# Client-side filing is independent of SMTP delivery. "server" disables APPEND.
config :cozy_checkout, :mailbox_sent_copy, mode: System.get_env("MAILBOX_SENT_COPY_MODE", "imap")

if config_env() == :prod do
  config :cozy_checkout,
         :email_from_address,
         System.get_env("MAILBOX_SMTP_FROM") || System.get_env("MAILBOX_IMAP_USERNAME") ||
           System.get_env("EMAIL_FROM_ADDRESS", "jindrichuvdum@jindrichuvdum.cz")
end

# Reply suggestions are opt-in and never send mail or modify bookings.
config :cozy_checkout, :mailbox_reply_ai,
  enabled: System.get_env("MAILBOX_REPLY_AI_ENABLED", "false") == "true",
  api_key: System.get_env("OPENAI_API_KEY"),
  model: System.get_env("MAILBOX_REPLY_AI_MODEL", "gpt-5.4-mini")

# Recipe proposals are independent of cooking saved procedures. Daily run ceilings
# bound spend by a configured model and at most 8,000 output tokens per request.
config :cozy_checkout, :recipe_ai,
  enabled: System.get_env("RECIPE_AI_ENABLED", "false") == "true",
  api_key: System.get_env("OPENAI_API_KEY"),
  model: System.get_env("RECIPE_AI_MODEL"),
  daily_runs: String.to_integer(System.get_env("RECIPE_AI_DAILY_RUNS", "20")),
  max_pending: String.to_integer(System.get_env("RECIPE_AI_MAX_PENDING", "3")),
  daily_token_budget: String.to_integer(System.get_env("RECIPE_AI_DAILY_TOKEN_BUDGET", "960000")),
  max_input_bytes: 40_000
