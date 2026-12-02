defmodule Kora.Repo.Migrations.ClubV2 do
  use Ecto.Migration

  # Ronel's second round (D015): who may post, idle rooms, a month's grace
  # before leaving a room, a bio and a photo for members.
  def change do
    alter table(:rooms) do
      # Only administrators post (« Annonces »).
      add :admins_only, :boolean, null: false, default: false
      # No owner left: hidden from members, kept for administrators.
      add :idle_since, :utc_datetime_usec
    end

    alter table(:memberships) do
      # The member no longer qualifies (a property sold): they keep the room
      # until then, and were told by e-mail.
      add :leaving_at, :utc_datetime_usec
    end

    alter table(:users) do
      add :bio, :string, size: 300
      add :avatar_key, :string
      add :avatar_version, :string
    end
  end
end
