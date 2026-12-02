defmodule Kora.Accounts.Session do
  @moduledoc "A signed-in device. The cookie carries the raw token, the table its hash."
  use Ecto.Schema

  schema "sessions" do
    belongs_to :user, Kora.Accounts.User
    field :token_hash, :binary
    field :user_agent, :string
    field :last_active_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
