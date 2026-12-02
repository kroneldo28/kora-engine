defmodule Kora.Repo do
  use Ecto.Repo,
    otp_app: :kora,
    adapter: Ecto.Adapters.Postgres
end
