defmodule Kora.Messaging.Block do
  @moduledoc "Un membre qui ne veut plus recevoir de messages privés d'un autre (D030)."
  use Ecto.Schema

  schema "blocks" do
    belongs_to :blocker, Kora.Accounts.User
    belongs_to :blocked, Kora.Accounts.User
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
