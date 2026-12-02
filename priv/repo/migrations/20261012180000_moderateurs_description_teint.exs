defmodule Kora.Repo.Migrations.ModerateursDescriptionTeint do
  @moduledoc """
  Trois demandes de Ronel pour Kwemou (12 octobre, D037) :

  - `rooms.description_by_host` : la description du salon vient de l'hôte
    (clé `description` du laissez-passer) ; Kora ne la laisse plus modifier.
  - `memberships.moderator` : ce membre modère ce salon (clé `moderator`),
    remis à jour à chaque laissez-passer.
  - `users.skin_tone` : le teint choisi pour les émojis de personnes et de
    mains ; vide, celui de l'instance (`KORA_DEFAULT_SKIN_TONE`).

  Valeurs par défaut sans réécriture coûteuse : rien ne change pour les salons,
  les appartenances et les membres existants.
  """
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :description_by_host, :boolean, null: false, default: false
    end

    alter table(:memberships) do
      add :moderator, :boolean, null: false, default: false
    end

    alter table(:users) do
      add :skin_tone, :string
    end
  end
end
