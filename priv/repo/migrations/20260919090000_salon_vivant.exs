defmodule Kora.Repo.Migrations.SalonVivant do
  use Ecto.Migration

  # Lot 1 of docs/audit-jumor.md (D012): reactions, replies, edits,
  # "handled" marks, and the member's country for the flag.
  def change do
    create table(:reactions) do
      add :message_id, references(:messages, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :emoji, :string, size: 16, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:reactions, [:message_id, :user_id, :emoji])
    create index(:reactions, [:message_id])

    alter table(:messages) do
      add :reply_to_id, references(:messages, on_delete: :nilify_all)
      add :edited_at, :utc_datetime_usec
      add :handled_at, :utc_datetime_usec
      add :handled_by_id, references(:users, on_delete: :nilify_all)
    end

    alter table(:users) do
      add :country, :string, size: 2
    end
  end
end
