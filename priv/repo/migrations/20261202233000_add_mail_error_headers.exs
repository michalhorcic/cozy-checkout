defmodule CozyCheckout.Repo.Migrations.AddMailErrorHeaders do
  use Ecto.Migration

  def change do
    alter table(:correspondence_occurrences) do
      add :error_sender, :string, size: 512
      add :error_subject, :string, size: 512
    end
  end
end
