defmodule Kora.Repo.Migrations.RetoursRonel do
  use Ecto.Migration

  # Ronel's feedback on the lively salon (D014).
  def up do
    # One reaction per member and message, as in WhatsApp: keep the latest.
    execute """
    delete from reactions r
    using reactions newer
    where r.message_id = newer.message_id and r.user_id = newer.user_id
      and (r.inserted_at, r.id) < (newer.inserted_at, newer.id)
    """

    drop unique_index(:reactions, [:message_id, :user_id, :emoji])
    create unique_index(:reactions, [:message_id, :user_id])

    # The daily digest: one e-mail a day at most.
    alter table(:users) do
      add :digest_sent_at, :utc_datetime_usec
    end
  end

  def down do
    alter table(:users) do
      remove :digest_sent_at
    end

    drop unique_index(:reactions, [:message_id, :user_id])
    create unique_index(:reactions, [:message_id, :user_id, :emoji])
  end
end
