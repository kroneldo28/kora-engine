defmodule Kora.Repo.Migrations.ModerationEtVeille do
  use Ecto.Migration

  def change do
    # Qui a supprimé, et quand. Une suppression par un administrateur laisse
    # une trace lisible à la place du message (D020) ; l'auteur qui se reprend
    # dans l'heure n'en laisse aucune.
    alter table(:messages) do
      add :deleted_by_id, references(:users, on_delete: :nilify_all)
      add :deleted_at, :utc_datetime_usec
    end
  end
end
