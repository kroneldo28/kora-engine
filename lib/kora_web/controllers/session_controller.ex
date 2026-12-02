defmodule KoraWeb.SessionController do
  @moduledoc """
  Signing in without a password: an e-mail, then its link or its code.

  The page never says whether an address belongs to a member: the same
  message follows every request, so the form cannot be used to test addresses.
  """
  use KoraWeb, :controller

  alias Kora.Accounts
  alias KoraWeb.UserAuth

  def new(conn, _params) do
    render(conn, :new, page_title: gettext("Entrer"), email: "")
  end

  def create(conn, %{"email" => email}) do
    account = conn.assigns.current_account

    result =
      case Accounts.get_user_by_email(account, email) do
        nil -> {:ok, nil}
        user -> send_sign_in(conn, account, user)
      end

    case result do
      {:ok, pending} ->
        conn
        |> put_session(:pending_sign_in, pending)
        |> put_flash(
          :info,
          gettext(
            "Si cette adresse est celle d'un membre, un e-mail vient de partir. Il contient un lien et un code."
          )
        )
        |> redirect(to: ~p"/entrer/code")

      {:error, :mail} ->
        conn
        |> put_flash(:error, mail_error())
        |> render(:new, page_title: gettext("Entrer"), email: email)
    end
  end

  @doc false
  def mail_error,
    do:
      gettext(
        "L'e-mail n'a pas pu partir. Réessayez dans un instant ; si cela recommence, prévenez-nous."
      )

  @doc "Sends the sign-in e-mail. `{:ok, auth_token_id}` or `{:error, :mail}`."
  def send_sign_in(conn, account, user) do
    {:ok, {id, token, code}} = Accounts.issue_sign_in(user)
    url = url(conn, ~p"/entrer/lien/#{token}")

    case account |> Kora.Emails.sign_in(user, url, code) |> Kora.Mailer.deliver() do
      {:ok, _} ->
        {:ok, id}

      {:error, reason} ->
        # The reason, never the address: no personal data in the logs.
        require Logger
        Logger.error("sign-in e-mail failed: #{inspect(reason) |> String.slice(0, 200)}")
        {:error, :mail}
    end
  end

  def code(conn, _params) do
    render(conn, :code, page_title: gettext("Votre code"))
  end

  def verify_code(conn, %{"code" => code}) do
    account = conn.assigns.current_account

    case Accounts.redeem_code(account, get_session(conn, :pending_sign_in), code) do
      {:ok, user} ->
        conn |> delete_session(:pending_sign_in) |> UserAuth.sign_in(user)

      {:error, :invalid} ->
        conn
        |> put_flash(
          :error,
          gettext("Ce code ne correspond pas. Vérifiez les six chiffres de l'e-mail.")
        )
        |> redirect(to: ~p"/entrer/code")

      {:error, :attempts} ->
        conn
        |> put_flash(
          :error,
          gettext(
            "Trop d'essais pour ce code. Demandez un nouvel e-mail, il en contiendra un autre."
          )
        )
        |> redirect(to: ~p"/entrer")

      {:error, :expired} ->
        conn
        |> put_flash(
          :error,
          gettext("Ce code a expiré ou a déjà servi. Demandez un nouvel e-mail.")
        )
        |> redirect(to: ~p"/entrer")
    end
  end

  # A GET shows a button, the POST spends the link: mail scanners that open
  # every link would otherwise use it before the member does.
  def magic_link(conn, %{"token" => token}) do
    render(conn, :magic_link, page_title: gettext("Entrer"), token: token)
  end

  def redeem(conn, %{"token" => token}) do
    case Accounts.redeem_token(conn.assigns.current_account, token) do
      {:ok, user} ->
        conn |> delete_session(:pending_sign_in) |> UserAuth.sign_in(user)

      :error ->
        conn
        |> put_flash(
          :error,
          gettext("Ce lien a expiré ou a déjà servi. Demandez un nouvel e-mail.")
        )
        |> redirect(to: ~p"/entrer")
    end
  end

  def delete(conn, _params) do
    UserAuth.sign_out(conn)
  end
end
