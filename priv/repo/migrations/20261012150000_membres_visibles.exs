defmodule Kora.Repo.Migrations.MembresVisibles do
  @moduledoc """
  Les membres visibles dès l'entrée (D036) : l'hôte marque un salon
  `members_visible` dans le laissez-passer ; ses membres actifs s'y voient
  sans avoir écrit. Faux par défaut : la règle de D015 (on découvre quelqu'un
  quand il écrit) reste celle de tous les salons existants.
  """
  use Ecto.Migration

  def change do
    alter table(:rooms) do
      add :members_visible, :boolean, null: false, default: false
    end
  end
end
