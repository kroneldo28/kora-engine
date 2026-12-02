defmodule Kora.Accounts.AuthToken do
  @moduledoc """
  A one-time sign-in: a link and a 6-digit code sent together.

  The link suits the phone that received the e-mail, the code suits another
  device. Only their hashes are stored.
  """
  use Ecto.Schema

  schema "auth_tokens" do
    belongs_to :user, Kora.Accounts.User
    field :token_hash, :binary
    field :code_hash, :binary
    field :attempts, :integer, default: 0
    field :used_at, :utc_datetime
    field :expires_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
