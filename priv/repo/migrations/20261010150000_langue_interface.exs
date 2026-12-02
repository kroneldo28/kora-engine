defmodule Kora.Repo.Migrations.LangueInterface do
  @moduledoc """
  La langue de l'interface de chaque membre (D033) : `fr`, `en`, `de` ou `it`,
  donnée par l'hôte dans le laissez-passer (`lang`). Le français par défaut.

  Distincte de `locale` (D011), qui choisit la traduction du nom des salons :
  Patrimoware envoie `locale` sans vouloir encore d'interface allemande.
  """
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :lang, :string, null: false, default: "fr"
    end
  end
end
