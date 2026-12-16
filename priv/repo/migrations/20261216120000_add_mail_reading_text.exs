defmodule CozyCheckout.Repo.Migrations.AddMailReadingText do
  use Ecto.Migration

  def change do
    alter table(:correspondence_messages) do
      add :display_text, :text
    end
  end
end
