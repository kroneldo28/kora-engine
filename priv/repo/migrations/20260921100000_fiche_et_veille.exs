defmodule Kora.Repo.Migrations.FicheEtVeille do
  use Ecto.Migration

  def change do
    # D'où vient une présence dans un salon : les données du compte de la
    # personne (Patrimoware), ou le droit d'un administrateur d'être partout.
    # Sans cette distinction, un salon né des biens d'un administrateur passait
    # en veille faute de « propriétaire » (D019).
    alter table(:memberships) do
      add :from_data, :boolean, null: false, default: false
    end

    # Combien de biens la personne déclare, si elle a choisi de le montrer.
    alter table(:users) do
      add :properties_count, :integer
    end

    # Les présences existantes des non-administrateurs viennent toutes des
    # données de leur compte : c'est ainsi qu'elles ont été créées.
    execute(
      """
      update memberships m
      set from_data = true
      from users u, rooms r
      where u.id = m.user_id and r.id = m.room_id
        and r.type = 'managed' and u.role <> 'administrator'
      """,
      "select 1"
    )
  end
end
