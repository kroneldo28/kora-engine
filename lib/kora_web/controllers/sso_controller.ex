defmodule KoraWeb.SsoController do
  @moduledoc """
  The entry from the host application (D010): a signed pass, posted inside
  the application's page, opens a session and lands on the requested room.
  """
  use KoraWeb, :controller

  require Logger

  alias Kora.{Accounts, Messaging, Sso}
  alias KoraWeb.UserAuth

  def create(conn, params) do
    account = conn.assigns.current_account

    with {:ok, claims} <- Sso.verify(params["token"], Application.get_env(:kora, :sso_secret)),
         {:ok, user} <- Accounts.enter_from_application(account, claims) do
      UserAuth.sign_in(conn, user, landing(user, params["salon"]))
    else
      {:error, reason} ->
        # The reason only: the pass carries an address, never logged.
        Logger.warning("sso refused: #{raison(reason)}")

        conn
        |> put_status(:forbidden)
        |> render(:refused, page_title: gettext("Club"), flash: %{})
    end
  end

  # Un changeset refusé se résume à ses champs et à ses contraintes : l'inspecter
  # écrivait le prénom et l'adresse de la personne dans le journal (D024).
  defp raison(%Ecto.Changeset{errors: errors}) do
    errors
    |> Enum.map_join(", ", fn {champ, {_msg, meta}} ->
      "#{champ}#{if meta[:constraint_name], do: " (#{meta[:constraint_name]})"}"
    end)
    |> then(&"changeset: #{&1}")
  end

  defp raison(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp raison(_), do: "autre"

  # A room the member belongs to — by its id, or by the key the host gave it
  # (D031) —, or the rooms page.
  defp landing(user, room) when is_binary(room) do
    case Integer.parse(room) do
      {id, ""} ->
        if Messaging.get_room(user, id), do: ~p"/salons/#{id}", else: ~p"/salons"

      _ ->
        case Messaging.get_room_by_key(user, String.slice(room, 0, 120)) do
          id when is_integer(id) -> ~p"/salons/#{id}"
          _ -> ~p"/salons"
        end
    end
  end

  defp landing(_user, _room), do: ~p"/salons"
end
