defmodule Kora.Messaging.Mention do
  @moduledoc "Un membre nommé par « @ » dans un message (D027)."
  use Ecto.Schema

  schema "mentions" do
    belongs_to :message, Kora.Messaging.Message
    belongs_to :user, Kora.Accounts.User
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
