defmodule CozyCheckout.Repo.Migrations.AddCorrespondenceDomainSuggestions do
  use Ecto.Migration

  def up do
    create table(:correspondence_public_email_domains, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :domain, :string, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:correspondence_public_email_domains, [:domain])

    execute(fn ->
      path =
        Application.app_dir(:cozy_checkout, "priv/correspondence/free-email-domains-9754280.json")

      bytes = File.read!(path)
      digest = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

      unless digest == "1cb211cf51ff60420cd53e7b3e7afd38881f953db16c898d6a559a2c9b33a198",
        do: raise("Public email domain snapshot checksum mismatch")

      additions =
        Application.app_dir(
          :cozy_checkout,
          "priv/correspondence/public-email-domains-additions-v1.txt"
        )
        |> File.read!()
        |> String.split()

      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

      (Jason.decode!(bytes) ++ additions)
      |> Enum.map(&(String.trim(&1) |> String.downcase()))
      |> Enum.uniq()
      |> Enum.map(
        &%{
          id: Ecto.UUID.dump!(Ecto.UUID.generate()),
          domain: &1,
          inserted_at: now,
          updated_at: now
        }
      )
      |> Enum.chunk_every(1000)
      |> Enum.each(&repo().insert_all("correspondence_public_email_domains", &1, log: false))
    end)

    execute("""
    CREATE FUNCTION cozy_correspondence_email_domain(address text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
      SELECT CASE WHEN btrim(address) ~ '^[^[:space:]@]+@[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$'
        AND length(split_part(btrim(address), '@', 2)) <= 253
        AND split_part(btrim(address), '@', 2) !~ '[.][0-9]+$'
        AND NOT EXISTS (SELECT 1 FROM unnest(string_to_array(split_part(btrim(address), '@', 2), '.')) label WHERE length(label) > 63)
        THEN lower(split_part(btrim(address), '@', 2)) ELSE NULL END
    $$
    """)

    execute("""
    CREATE FUNCTION cozy_correspondence_private_email_domain(address text) RETURNS boolean
    LANGUAGE sql STABLE STRICT AS $$
      SELECT normalized.domain IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM correspondence_public_email_domains p
        WHERE p.domain IN (
          SELECT array_to_string((string_to_array(normalized.domain, '.'))[i:], '.')
          FROM generate_series(1, array_length(string_to_array(normalized.domain, '.'), 1) - 1) i
        )
      ) FROM (SELECT cozy_correspondence_email_domain(address) AS domain) normalized
    $$
    """)

    create index(:guests, ["cozy_correspondence_email_domain(email)"],
             name: :guests_correspondence_domain_index,
             where: "deleted_at IS NULL AND email IS NOT NULL"
           )
  end

  def down do
    drop index(:guests, ["cozy_correspondence_email_domain(email)"],
           name: :guests_correspondence_domain_index
         )

    execute("DROP FUNCTION cozy_correspondence_private_email_domain(text)")
    execute("DROP FUNCTION cozy_correspondence_email_domain(text)")
    drop table(:correspondence_public_email_domains)
  end
end
