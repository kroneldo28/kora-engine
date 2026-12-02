defmodule Kora.Repo.Migrations.MessagesPrivesEpingle do
  @moduledoc """
  Messages privés, blocage, bienvenue et message épinglé (D030).

  - Un message privé vit dans un salon de type `direct`, à deux membres
    exactement, retrouvé par sa clé `direct:<id>:<id>` (le plus petit d'abord).
    **Les administrateurs n'y entrent pas** : la règle « l'équipe est dans tous
    les salons » (D015) ne vaut pas pour eux.
  - `accepts_direct_messages` : un membre peut ne recevoir de messages privés
    que de l'équipe et du concierge.
  - `blocks` : qui ne veut plus recevoir de messages privés de qui.
  - `welcomed_at` : le message de bienvenue n'est envoyé qu'une fois.
  - Un message épinglé par salon, posé par un administrateur.
  """
  use Ecto.Migration

  def up do
    drop constraint(:rooms, :rooms_type)
    create constraint(:rooms, :rooms_type, check: "type in ('open', 'managed', 'team', 'direct')")

    alter table(:rooms) do
      add :pinned_message_id, references(:messages, on_delete: :nilify_all)
      add :pinned_by_id, references(:users, on_delete: :nilify_all)
      add :pinned_at, :utc_datetime_usec
    end

    alter table(:users) do
      add :accepts_direct_messages, :boolean, null: false, default: true
      add :welcomed_at, :utc_datetime_usec
    end

    create table(:blocks) do
      add :blocker_id, references(:users, on_delete: :delete_all), null: false
      add :blocked_id, references(:users, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:blocks, [:blocker_id, :blocked_id])
    create constraint(:blocks, :blocks_pas_soi_meme, check: "blocker_id <> blocked_id")
  end

  def down do
    drop table(:blocks)

    alter table(:users) do
      remove :welcomed_at
      remove :accepts_direct_messages
    end

    alter table(:rooms) do
      remove :pinned_at
      remove :pinned_by_id
      remove :pinned_message_id
    end

    execute "DELETE FROM rooms WHERE type = 'direct'"
    drop constraint(:rooms, :rooms_type)
    create constraint(:rooms, :rooms_type, check: "type in ('open', 'managed', 'team')")
  end
end
