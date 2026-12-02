defmodule Kora.Messaging.Membership do
  @moduledoc """
  A member in a room.

  `last_read_at` drives the unread mark; `notified_at` makes sure a member
  gets one e-mail per room between two visits, not one per message.

  `from_data` says the person is here because of their own account — their
  country, their properties, their group — and not because administrators are
  everywhere. Only those presences keep a room awake (D019).

  `moderator` says the host made this member a moderator of this room (D037):
  in this room only, they moderate as the team does.
  """
  use Ecto.Schema

  schema "memberships" do
    belongs_to :room, Kora.Messaging.Room
    belongs_to :user, Kora.Accounts.User
    field :last_read_at, :utc_datetime_usec
    field :notified_at, :utc_datetime_usec
    field :leaving_at, :utc_datetime_usec
    field :active, :boolean, default: true
    field :from_data, :boolean, default: false
    # Modère ce salon (D037) : posé par l'hôte (`moderator` dans le
    # laissez-passer), remis à jour à chaque passage ; absent, faux.
    field :moderator, :boolean, default: false
    timestamps(type: :utc_datetime)
  end
end
