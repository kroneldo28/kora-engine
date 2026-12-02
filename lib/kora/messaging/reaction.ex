defmodule Kora.Messaging.Reaction do
  @moduledoc "An emoji a member puts on a message. One of each per member and message."
  use Ecto.Schema

  schema "reactions" do
    belongs_to :message, Kora.Messaging.Message
    belongs_to :user, Kora.Accounts.User
    field :emoji, :string
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
