defmodule KoraWeb.HostApiController do
  @moduledoc """
  What the host application may ask the club (D017), by a request signed
  with the shared secret (`Kora.Sso.verify_api/3`).

  `POST /api/non-lus` with `token` → `{"rooms": n}`, the number of the
  member's rooms with something new: the green dot next to « Club » in
  Patrimoware. Nothing else leaves — no room names, no messages.

  `POST /api/depart` with `token` (audience `leave`) → the member deleted
  their account in the host application: their club profile is erased
  (D025). Each request is signed for its own audience: a pass for one never
  opens the other.

  `POST /api/synchro` with `token` (audience `sync`, D040) → the claims of a
  sign-in pass (`Kora.Sso`): the member is created or updated, joins and
  leaves their rooms, exactly as at an entry — but no session is opened. The
  host calls it whenever what it knows of a member changes (accepted at an
  event, a new status…), so the member is in their rooms, seen there and
  counted in `/api/non-lus` before they ever open the club. `{"ok": true}`;
  refused (`403`, `{"error": "refused"}`) like the other requests.
  """
  use KoraWeb, :controller

  import Ecto.Query

  require Logger

  alias Kora.{Accounts, Messaging, Repo, Sso}
  alias Kora.Accounts.User

  def unread(conn, params) do
    with %Accounts.Account{} = account <- Accounts.get_account_by_slug(conn.assigns[:tenant_slug]),
         {:ok, %{"sub" => sub}} <-
           Sso.verify_api(params["token"], Application.get_env(:kora, :sso_secret), "unread") do
      user =
        Repo.one(
          from u in User,
            where: u.account_id == ^account.id and u.external_id == ^sub and u.active
        )

      # `member` dit seulement si le club connaît déjà cette personne : c'est ce
      # qui permet à Patrimoware de l'inviter une fois, sans jamais la relancer
      # après sa première visite. Aucun autre fait ne sort d'ici.
      # Un membre synchronisé par l'hôte (D040) sans être jamais venu n'est
      # pas encore « venu » : `member` reste faux jusqu'à sa première entrée.
      json(conn, %{
        rooms: if(user, do: Messaging.unread_rooms(user), else: 0),
        member: user != nil and user.last_authenticated_at != nil
      })
    else
      _ -> conn |> put_status(:forbidden) |> json(%{error: "refused"})
    end
  end

  def sync(conn, params) do
    with %Accounts.Account{} = account <- Accounts.get_account_by_slug(conn.assigns[:tenant_slug]),
         {:ok, claims} <-
           Sso.verify_sync(params["token"], Application.get_env(:kora, :sso_secret)),
         {:ok, _user} <- Accounts.sync_from_application(account, claims) do
      json(conn, %{ok: true})
    else
      {:error, reason} ->
        # La raison seulement : la requête porte une adresse, jamais écrite.
        Logger.warning("sync refused: #{if is_atom(reason), do: reason, else: "autre"}")
        conn |> put_status(:forbidden) |> json(%{error: "refused"})

      _ ->
        conn |> put_status(:forbidden) |> json(%{error: "refused"})
    end
  end

  def leave(conn, params) do
    with %Accounts.Account{} = account <- Accounts.get_account_by_slug(conn.assigns[:tenant_slug]),
         {:ok, %{"sub" => sub}} <-
           Sso.verify_api(params["token"], Application.get_env(:kora, :sso_secret), "leave"),
         {:ok, resultat} <- Accounts.erase_from_application(account, sub) do
      json(conn, %{erased: resultat != :absent})
    else
      _ -> conn |> put_status(:forbidden) |> json(%{error: "refused"})
    end
  end
end
