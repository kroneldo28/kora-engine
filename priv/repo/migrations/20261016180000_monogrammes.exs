defmodule Kora.Repo.Migrations.Monogrammes do
  @moduledoc """
  L'initiale que l'hôte dessine pour un membre sans photo (D040) : clé
  `monogram` du laissez-passer et de la synchronisation (`letter`, `bg`, `fg`,
  `pattern`, validés champ par champ). Vide : les initiales calculées par Kora,
  comme avant. Rien ne change pour les membres existants.
  """
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :host_monogram, :map
    end
  end
end
