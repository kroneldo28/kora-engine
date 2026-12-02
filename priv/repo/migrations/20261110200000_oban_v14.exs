defmodule Kora.Repo.Migrations.ObanV14 do
  @moduledoc """
  Le schéma d'Oban à jour pour Oban 2.24 (D046), qui refuse de démarrer en test
  sur un schéma plus ancien. V13 : deux index sur `oban_jobs` ; V14 : l'état
  `suspended` dans l'enum, réservé à Oban Pro. Rien à reprendre dans les données.
  """
  use Ecto.Migration

  def up, do: Oban.Migration.up(version: 14)
  def down, do: Oban.Migration.down(version: 13)
end
