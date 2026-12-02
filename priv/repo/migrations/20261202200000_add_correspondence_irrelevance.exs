defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceIrrelevance do
  use Ecto.Migration

  def change do
    alter table(:correspondence_assignments) do
      add :irrelevant, :boolean, null: false, default: false
    end

    create constraint(:correspondence_assignments, :irrelevant_has_no_booking,
             check: "NOT irrelevant OR booking_id IS NULL"
           )
  end
end
