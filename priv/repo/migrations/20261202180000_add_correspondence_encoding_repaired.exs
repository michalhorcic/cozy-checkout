defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceEncodingRepaired do
  use Ecto.Migration

  def change do
    alter table(:correspondence_messages) do
      add :encoding_repaired, :boolean, null: false, default: false
    end
  end
end
