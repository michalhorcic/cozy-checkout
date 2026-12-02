defmodule CozyCheckout.Repo.Migrations.AddMailErrorVisibility do
  use Ecto.Migration

  def change do
    alter table(:correspondence_occurrences) do
      add :error_hidden, :boolean, null: false, default: false
    end
  end
end
