defmodule Kora.Repo.Migrations.PastillesStatut do
  @moduledoc """
  La pastille de statut que l'hôte donne à un membre (D039) : clé `badge` du
  laissez-passer. `host_badge_kind` (`organizer` | `ambassador`) choisit la
  couleur et l'icône ; `host_badge_label` est le texte de l'infobulle, déjà
  traduit par l'hôte. Vides : pas de pastille. Rien ne change pour les
  membres existants.
  """
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :host_badge_kind, :string
      add :host_badge_label, :string
    end
  end
end
