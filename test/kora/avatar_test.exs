defmodule Kora.AvatarTest do
  use KoraWeb.ConnCase, async: false

  import Kora.Fixtures
  alias Kora.Workers.FetchAvatar

  setup do
    Application.put_env(:kora, :avatar_hosts, ["projet.supabase.co"])
    on_exit(fn -> Application.put_env(:kora, :avatar_hosts, []) end)
  end

  test "a photo is fetched from the host's storage only, over HTTPS" do
    assert :ok =
             FetchAvatar.allowed(
               "https://projet.supabase.co/storage/v1/object/sign/avatars/x.jpg?token=t"
             )

    assert {:error, :host} = FetchAvatar.allowed("http://projet.supabase.co/x.jpg")
    assert {:error, :host} = FetchAvatar.allowed("https://169.254.169.254/latest/meta-data")
    assert {:error, :host} = FetchAvatar.allowed("https://projet.supabase.co.evil.example/x.jpg")
  end

  test "only image bytes are kept" do
    assert {:error, :not_an_image} =
             Kora.Uploads.store_bytes("<svg onload=alert(1)>", "avatars/t")

    assert {:ok, "avatars/t.png", "image/png"} =
             Kora.Uploads.store_bytes(png_bytes(), "avatars/t")
  end

  test "a photo is served to the members of the community only", %{conn: conn} do
    account = account_fixture()
    {:ok, key, _} = Kora.Uploads.store_bytes(png_bytes(), "avatars/test-photo")

    owner =
      user_fixture(account)
      |> Ecto.Changeset.change(avatar_key: key, avatar_version: "1")
      |> Kora.Repo.update!()

    member = user_fixture(account)
    member_conn = %{conn | host: "club.lvh.me"} |> sign_in(member)
    assert response(get(member_conn, ~p"/avatars/#{owner.id}"), 200) == png_bytes()

    stranger = account_fixture("autre") |> user_fixture()
    stranger_conn = build_conn() |> Map.put(:host, "autre.lvh.me") |> sign_in(stranger)
    assert response(get(stranger_conn, ~p"/avatars/#{owner.id}"), 404)
  end

  test "with entry from the host only, the sign-in page leads back to it", %{conn: conn} do
    account_fixture()
    Application.put_env(:kora, :club_url, "https://patrimoware.com/club")
    Application.put_env(:kora, :entry_from_host_only, true)

    on_exit(fn ->
      Application.put_env(:kora, :club_url, nil)
      Application.put_env(:kora, :entry_from_host_only, false)
    end)

    conn = get(%{conn | host: "club.lvh.me"}, ~p"/entrer")
    assert redirected_to(conn) == "https://patrimoware.com/club"

    assert redirected_to(
             get(%{build_conn() | host: "club.lvh.me"}, ~p"/rejoindre/invitation-club")
           ) ==
             "https://patrimoware.com/club"
  end
end
