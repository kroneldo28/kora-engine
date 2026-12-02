defmodule Kora.Repo.Migrations.NomsCourts do
  @moduledoc """
  Le nom court que l'hôte donne d'un membre (D042) : clé `short_name` du
  laissez-passer et de la synchronisation, texte brut de 40 caractères au plus.
  Il sert aux mentions « @ » : « @Awa » plutôt que « @Awa · Famille
  Kouakep ». Vide : la mention reprend le nom complet, comme avant.
  """
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :short_name, :string
    end
  end
end
