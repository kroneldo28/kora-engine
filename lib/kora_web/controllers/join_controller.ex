defmodule KoraWeb.JoinController do
  @moduledoc "The invitation link: a name, an address, and the sign-in e-mail follows."
  use KoraWeb, :controller

  alias Kora.Accounts
  alias KoraWeb.SessionController

  import Phoenix.Component, only: [to_form: 2]

  plug :check_code

  def new(conn, _params) do
    render(conn, :new,
      page_title: gettext("Rejoindre"),
      form: to_form(Accounts.change_registration(), as: :membre)
    )
  end

  def create(conn, %{"membre" => attrs}) do
    account = conn.assigns.current_account

    case Accounts.join(account, attrs) do
      {:ok, user} ->
        case SessionController.send_sign_in(conn, account, user) do
          {:ok, pending} ->
            conn
            |> put_session(:pending_sign_in, pending)
            |> put_flash(
              :info,
              gettext("Un e-mail vient de partir vers %{email}. Il contient un lien et un code.",
                email: user.email_address
              )
            )
            |> redirect(to: ~p"/entrer/code")

          {:error, :mail} ->
            conn
            |> put_flash(:error, SessionController.mail_error())
            |> render(:new,
              page_title: gettext("Rejoindre"),
              form: to_form(Accounts.change_registration(attrs), as: :membre)
            )
        end

      {:error, changeset} ->
        render(conn, :new,
          page_title: gettext("Rejoindre"),
          form: to_form(changeset, as: :membre)
        )
    end
  end

  defp check_code(conn, _opts) do
    if Accounts.get_account_by_join_code(conn.assigns.current_account, conn.params["code"]) do
      assign(conn, :join_code, conn.params["code"])
    else
      conn
      |> put_status(:not_found)
      |> render(:invalid, page_title: gettext("Invitation"))
      |> halt()
    end
  end
end
