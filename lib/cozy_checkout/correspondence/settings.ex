defmodule CozyCheckout.Correspondence.Settings do
  @moduledoc "One durable signature shared by new mailbox drafts."
  use Ecto.Schema
  import Ecto.Changeset
  alias CozyCheckout.{Repo, Correspondence.RichText}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "correspondence_settings" do
    field :scope, :string, default: "global"
    field :signature_html, :string, default: ""
    field :signature_text, :string, default: ""
    field :lock_version, :integer, default: 1
    timestamps(type: :utc_datetime_usec)
  end

  def get!, do: Repo.get_by!(__MODULE__, scope: "global")

  def changeset(settings, attrs) do
    settings
    |> cast(attrs, [:signature_html], empty_values: [nil])
    |> RichText.changeset(attrs, [{:signature_text, :signature_html, :signature}])
    |> unique_constraint(:scope)
    |> check_constraint(:scope, name: :global_scope)
  end

  def save(settings, attrs) do
    settings
    |> changeset(attrs)
    |> optimistic_lock(:lock_version)
    |> Repo.update(
      stale_error_field: :base,
      stale_error_message:
        "Podpis se změnil v jiném okně. Zkopírujte si místní obsah a znovu načtěte nastavení."
    )
  end

  def snapshot do
    settings = get!()
    %{signature: settings.signature_text, signature_html: settings.signature_html}
  end
end
