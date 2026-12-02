defmodule CozyCheckout.Repo.Migrations.IndexCorrespondenceContactEmail do
  use Ecto.Migration

  def change do
    create index(:guests, ["lower(btrim(email))"],
             name: :guests_correspondence_email_index,
             where: "deleted_at IS NULL AND email IS NOT NULL"
           )
  end
end
