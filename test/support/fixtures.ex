defmodule Kora.Fixtures do
  @moduledoc "A community with two rooms, and its members."
  alias Kora.{Accounts, Messaging}

  def account_fixture(slug \\ "club") do
    {:ok, account} =
      Accounts.create_account(%{
        name: "Club #{slug}",
        slug: slug,
        join_code: "invitation-#{slug}"
      })

    {:ok, _} = Messaging.create_room(account, %{name: "Vos retours", position: 1})
    {:ok, _} = Messaging.create_room(account, %{name: "Entre pilotes", position: 2})
    account
  end

  def user_fixture(account, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    {:ok, user} =
      Accounts.join(
        account,
        Map.merge(%{"name" => "Membre #{n}", "email_address" => "membre#{n}@exemple.com"}, attrs)
      )

    user
  end

  def admin_fixture(account) do
    {:ok, admin} = account |> user_fixture() |> Accounts.make_admin()
    admin
  end

  def room_of(user), do: user |> Messaging.list_rooms() |> hd()

  @doc "A sign-in pass from the host, as Patrimoware would send it."
  def sso_claims(overrides \\ %{}) do
    now = System.os_time(:second)

    Map.merge(
      %{
        "v" => 1,
        "sub" => "profil-1",
        "email" => "awa@exemple.com",
        "name" => "Awa",
        "rooms" => [%{"key" => "land:BY", "name" => "Bavière", "position" => 20}],
        "iat" => now,
        "exp" => now + 60,
        "jti" => Ecto.UUID.generate()
      },
      overrides
    )
  end

  @png <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0>>
  def png_bytes, do: @png
end
