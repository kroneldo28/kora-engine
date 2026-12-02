defmodule Kora.Repo.Migrations.ClubIntegre do
  use Ecto.Migration

  # Patrimoware signs members in and places them in rooms (D010).
  def change do
    alter table(:users) do
      # The member's id in the application that signs them in. Opaque.
      add :external_id, :string
    end

    create unique_index(:users, [:account_id, :external_id], where: "external_id is not null")

    alter table(:rooms) do
      # Stable name given by the application for the rooms it manages.
      add :key, :string
    end

    create unique_index(:rooms, [:account_id, :key], where: "key is not null")

    drop constraint(:rooms, :rooms_type)
    create constraint(:rooms, :rooms_type, check: "type in ('open', 'managed')")

    # A signed entry serves once.
    create table(:sso_nonces) do
      add :jti, :string, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:sso_nonces, [:jti])
  end
end
