defmodule Kora.Repo.Migrations.SalonsArchives do
  @moduledoc """
  Les salons archivés (D034) : l'hôte marque un salon `archived` dans le
  laissez-passer ; ses membres le relisent, n'y écrivent plus. `archived_at`
  est posé au premier laissez-passer qui le dit. `KORA_ARCHIVE_READABLE_DAYS`
  plus tard, le salon est retiré (`retired_at`) : plus aucun membre n'y a
  accès, les données restent en base pour l'exploitation seulement.
  """
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :archived_at, :utc_datetime
      add :retired_at, :utc_datetime
    end

    create index(:rooms, [:archived_at], where: "archived_at IS NOT NULL")
  end
end
