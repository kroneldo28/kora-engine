defmodule Kora.Repo.Migrations.FeedbacksEquipe do
  @moduledoc """
  Feedbacks réservé à l'équipe jusqu'au lancement (D028).

  Un salon de type « team » n'accueille que les administrateurs. Les pilotes
  donnent leurs retours dans « Pilotes » ; Feedbacks s'ouvrira à tous au
  lancement, par `Kora.Release.ouvrir_feedbacks/1`. Les messages restent ; les
  membres qui ne sont pas de l'équipe en sortent.
  """
  use Ecto.Migration

  def up do
    drop constraint(:rooms, :rooms_type)
    create constraint(:rooms, :rooms_type, check: "type in ('open', 'managed', 'team')")

    execute "UPDATE rooms SET type = 'team' WHERE name = 'Feedbacks' AND type = 'open'"

    execute """
    UPDATE memberships SET active = false, updated_at = now()
      FROM rooms r, users u
     WHERE memberships.room_id = r.id
       AND memberships.user_id = u.id
       AND r.type = 'team'
       AND u.role <> 'administrator'
    """
  end

  def down do
    execute "UPDATE rooms SET type = 'open' WHERE type = 'team'"
    drop constraint(:rooms, :rooms_type)
    create constraint(:rooms, :rooms_type, check: "type in ('open', 'managed')")
  end
end
