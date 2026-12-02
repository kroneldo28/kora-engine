defmodule Kora.Accounts.Account do
  @moduledoc "A community. One deployment may serve one or many (D008, D009)."
  use Ecto.Schema
  import Ecto.Changeset

  schema "accounts" do
    field :name, :string
    field :slug, :string
    field :join_code, :string
    field :theme, :string, default: "light"
    field :active, :boolean, default: true
    timestamps(type: :utc_datetime)
  end

  def changeset(account, attrs) do
    account
    |> cast(attrs, [:name, :slug, :join_code, :theme, :active])
    |> validate_required([:name, :slug, :join_code])
    |> validate_format(:slug, ~r/^[a-z0-9-]+$/)
    |> validate_format(:join_code, ~r/^[A-Za-z0-9-]{8,}$/)
    |> unique_constraint(:slug)
    |> unique_constraint(:join_code)
  end
end
