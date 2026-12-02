defmodule Kora.AccountsTest do
  use Kora.DataCase, async: true

  import Kora.Fixtures
  alias Kora.{Accounts, Messaging}
  alias Kora.Accounts.AuthToken

  setup do
    account = account_fixture()
    %{account: account, user: user_fixture(account)}
  end

  describe "join/2" do
    test "creates the member and puts them in every open room", %{account: account} do
      {:ok, user} =
        Accounts.join(account, %{"name" => " Awa ", "email_address" => " Awa@Exemple.com "})

      assert user.name == "Awa"
      assert user.email_address == "awa@exemple.com"
      assert length(Messaging.list_rooms(user)) == 2
    end

    test "joining twice finds the same member", %{account: account, user: user} do
      assert {:ok, again} =
               Accounts.join(account, %{
                 "name" => "Autre nom",
                 "email_address" => String.upcase(user.email_address)
               })

      assert again.id == user.id
    end

    test "refuses an incomplete address", %{account: account} do
      assert {:error, changeset} =
               Accounts.join(account, %{"name" => "Awa", "email_address" => "awa@"})

      assert %{email_address: [_]} = errors_on(changeset)
    end

    test "the same address in two communities makes two members", %{user: user} do
      other = account_fixture("autre")
      {:ok, twin} = Accounts.join(other, %{"name" => "X", "email_address" => user.email_address})
      refute twin.id == user.id
    end
  end

  describe "the invitation" do
    test "opens with its exact code only", %{account: account} do
      assert Accounts.get_account_by_join_code(account, "invitation-club")
      refute Accounts.get_account_by_join_code(account, "invitation-clu")
      refute Accounts.get_account_by_join_code(account, nil)
    end
  end

  describe "sign-in by link" do
    test "works once", %{account: account, user: user} do
      {:ok, {_id, token, _code}} = Accounts.issue_sign_in(user)
      assert {:ok, signed} = Accounts.redeem_token(account, token)
      assert signed.id == user.id
      assert signed.last_authenticated_at
      assert :error = Accounts.redeem_token(account, token)
    end

    test "never in another community", %{user: user} do
      {:ok, {_id, token, _code}} = Accounts.issue_sign_in(user)
      assert :error = Accounts.redeem_token(account_fixture("autre"), token)
    end

    test "expires", %{account: account, user: user} do
      {:ok, {id, token, _code}} = Accounts.issue_sign_in(user)

      Repo.get!(AuthToken, id)
      |> Ecto.Changeset.change(expires_at: ~U[2020-01-01 00:00:00Z])
      |> Repo.update!()

      assert :error = Accounts.redeem_token(account, token)
    end

    test "a new e-mail spends the previous one", %{account: account, user: user} do
      {:ok, {_, first, _}} = Accounts.issue_sign_in(user)
      {:ok, {_, second, _}} = Accounts.issue_sign_in(user)
      assert :error = Accounts.redeem_token(account, first)
      assert {:ok, _} = Accounts.redeem_token(account, second)
    end

    test "only hashes are stored", %{user: user} do
      {:ok, {id, token, code}} = Accounts.issue_sign_in(user)
      stored = Repo.get!(AuthToken, id)
      refute stored.token_hash == token
      refute stored.code_hash == code
    end
  end

  describe "sign-in by code" do
    test "accepts the code, with or without the space", %{account: account, user: user} do
      {:ok, {id, _token, code}} = Accounts.issue_sign_in(user)
      spaced = String.slice(code, 0, 3) <> " " <> String.slice(code, 3, 3)
      assert {:ok, _} = Accounts.redeem_code(account, id, spaced)
      assert {:error, :expired} = Accounts.redeem_code(account, id, code)
    end

    test "five wrong codes spend the sign-in, even before the right one", %{
      account: account,
      user: user
    } do
      {:ok, {id, _token, code}} = Accounts.issue_sign_in(user)
      wrong = if code == "000000", do: "111111", else: "000000"

      for _ <- 1..4, do: assert({:error, :invalid} = Accounts.redeem_code(account, id, wrong))
      assert {:error, :attempts} = Accounts.redeem_code(account, id, wrong)
      assert {:error, :expired} = Accounts.redeem_code(account, id, code)
    end

    test "without a pending sign-in", %{account: account} do
      assert {:error, :expired} = Accounts.redeem_code(account, nil, "123456")
    end
  end

  describe "sessions" do
    test "open, read, close", %{account: account, user: user} do
      token = Accounts.create_session(user, "Safari")
      assert Accounts.get_user_by_session_token(account, token).id == user.id
      refute Accounts.get_user_by_session_token(account_fixture("autre"), token)
      Accounts.delete_session(token)
      refute Accounts.get_user_by_session_token(account, token)
    end

    test "a deactivated member is out", %{account: account, user: user} do
      token = Accounts.create_session(user)
      user |> Ecto.Changeset.change(active: false) |> Repo.update!()
      refute Accounts.get_user_by_session_token(account, token)
    end
  end
end
