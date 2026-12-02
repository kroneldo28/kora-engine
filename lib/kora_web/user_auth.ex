defmodule KoraWeb.UserAuth do
  @moduledoc """
  The community and the member behind a request.

  The community comes from the host (`KoraWeb.Plugs.TenantResolver`); the
  member from the session cookie, which carries a raw session token checked
  against its hash (`Kora.Accounts`).
  """
  use KoraWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias Kora.Accounts

  @session_key "session_token"

  ## Plugs

  @doc "Loads the community named by the host, or answers 404."
  def fetch_account(conn, _opts) do
    case Accounts.get_account_by_slug(conn.assigns[:tenant_slug]) do
      nil ->
        conn
        |> put_status(:not_found)
        |> put_view(html: KoraWeb.ErrorHTML)
        |> render(:"404")
        |> halt()

      account ->
        assign(conn, :current_account, account)
    end
  end

  def fetch_current_user(conn, _opts) do
    token = get_session(conn, @session_key)
    user = Accounts.get_user_by_session_token(conn.assigns.current_account, token)
    assign(conn, :current_user, user)
  end

  def require_user(conn, _opts) do
    if conn.assigns.current_user do
      conn
    else
      conn
      |> maybe_store_return_to()
      |> redirect(to: ~p"/entrer")
      |> halt()
    end
  end

  def redirect_if_signed_in(conn, _opts) do
    if conn.assigns.current_user do
      conn |> redirect(to: ~p"/") |> halt()
    else
      conn
    end
  end

  ## Session

  def sign_in(conn, user, to \\ nil) do
    token = Accounts.create_session(user, conn |> get_req_header("user-agent") |> List.first())
    return_to = to || get_session(conn, :return_to)

    conn
    |> renew_session()
    |> put_session(@session_key, token)
    |> put_session(:live_socket_id, "sessions:#{Base.url_encode64(:crypto.hash(:sha256, token))}")
    |> redirect(to: return_to || ~p"/")
  end

  def sign_out(conn) do
    token = get_session(conn, @session_key)
    Accounts.delete_session(token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      KoraWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> redirect(to: ~p"/entrer")
  end

  defp renew_session(conn) do
    delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  # Only paths of this site, never a full URL: no open redirect.
  defp maybe_store_return_to(%{method: "GET", request_path: "/" <> _ = path} = conn),
    do: put_session(conn, :return_to, path)

  defp maybe_store_return_to(conn), do: conn

  ## LiveView

  @doc "What a live session needs from the request besides the cookie."
  def live_session(conn), do: %{"tenant_slug" => conn.assigns[:tenant_slug]}

  def on_mount(:require_user, _params, session, socket) do
    socket = mount_current(socket, session)

    if socket.assigns.current_user do
      {:cont, socket}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/entrer")}
    end
  end

  defp mount_current(socket, session) do
    socket
    |> Phoenix.Component.assign_new(:current_account, fn ->
      Accounts.get_account_by_slug(session["tenant_slug"])
    end)
    |> then(fn socket ->
      Phoenix.Component.assign_new(socket, :current_user, fn ->
        Accounts.get_user_by_session_token(socket.assigns.current_account, session[@session_key])
      end)
    end)
  end
end
