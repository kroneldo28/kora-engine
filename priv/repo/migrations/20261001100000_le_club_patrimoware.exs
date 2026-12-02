defmodule Kora.Repo.Migrations.LeClubPatrimoware do
  @moduledoc """
  « Le Club Patrimoware », avec son article, comme partout ailleurs dans
  Patrimoware (D026). Une donnée et non du code : le nom de la communauté vit
  en base, posé par `Kora.Release.setup/4`.
  """
  use Ecto.Migration

  def up do
    execute "UPDATE accounts SET name = 'Le Club Patrimoware' WHERE name = 'Club Patrimoware'"
  end

  def down do
    execute "UPDATE accounts SET name = 'Club Patrimoware' WHERE name = 'Le Club Patrimoware'"
  end
end
