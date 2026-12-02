defmodule Kora.Accounts do
  @moduledoc """
  Communities, members, and passwordless sign-in.

  Sign-in is one e-mail carrying both a link and a 6-digit code (D009): the
  link for the phone that reads the mail, the code for the computer next to
  it. Nothing secret is stored in clear — tokens, codes and sessions are
  hashed, so a copy of the database opens nothing.
  """
  import Ecto.Query

  alias Kora.Accounts.{Account, AuthToken, Session, User}
  alias Kora.Repo
  alias Kora.Workers.{FetchAvatar, Welcome}

  @token_validity_minutes 20
  @max_code_attempts 5
  @session_touch_after_seconds 3600

  ## Accounts

  def get_account_by_slug(slug) when is_binary(slug),
    do: Repo.get_by(Account, slug: slug, active: true)

  def get_account_by_slug(_), do: nil

  def get_account_by_join_code(%Account{} = account, code) when is_binary(code) do
    if Plug.Crypto.secure_compare(account.join_code, code), do: account
  end

  def get_account_by_join_code(_, _), do: nil

  def create_account(attrs) do
    %Account{} |> Account.changeset(attrs) |> Repo.insert()
  end

  def generate_join_code, do: random_string(9)

  ## Members

  def get_user!(%Account{id: account_id}, id),
    do: Repo.get_by!(User, id: id, account_id: account_id, active: true)

  def get_user_by_email(%Account{id: account_id}, email) when is_binary(email) do
    email = email |> String.trim() |> String.downcase()
    Repo.get_by(User, account_id: account_id, email_address: email, active: true)
  end

  def get_user_by_email(_, _), do: nil

  def list_users(%Account{id: account_id}) do
    User |> where(account_id: ^account_id, active: true) |> order_by(:name) |> Repo.all()
  end

  def change_registration(attrs \\ %{}), do: User.registration_changeset(%User{}, attrs)

  @doc """
  Joins a community, or finds the member who already did.

  Joining twice is not an error: someone who lost their session comes back
  through the same invitation, and gets a sign-in e-mail like anyone else.
  """
  def join(%Account{} = account, attrs) do
    changeset = User.registration_changeset(%User{account_id: account.id}, attrs)

    with {:ok, email} <- fetch_valid_email(changeset) do
      find_or_insert_member(get_user_by_email(account, email), changeset)
    end
  end

  defp find_or_insert_member(%User{} = user, _changeset), do: {:ok, user}

  defp find_or_insert_member(nil, changeset),
    do: Repo.transaction(fn -> insert_member(changeset) end)

  defp insert_member(changeset) do
    case Repo.insert(changeset) do
      {:ok, user} ->
        Kora.Messaging.join_open_rooms(user)
        user

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp fetch_valid_email(changeset) do
    if changeset.valid?,
      do: {:ok, Ecto.Changeset.get_field(changeset, :email_address)},
      else: {:error, Map.put(changeset, :action, :insert)}
  end

  @doc """
  The member behind a pass from the host application (`Kora.Sso`), created
  on first entry and kept in step afterwards: name and address follow the
  application, which is where the member changes them.

  Found by `external_id`, or by address the first time, so an administrator
  who joined by invitation keeps their messages when they first come from
  the application.
  """
  def enter_from_application(%Account{} = account, claims),
    do: apply_host_claims(account, claims, :entry)

  @doc """
  The member as the host's back end describes them, without their visit
  (D040, `POST /api/synchro`): the same claims as a pass, applied the same
  way — created or updated, profile, photo, badge, monogram, rooms joined and
  left —, but no session and no « last visit »: the person has not come yet.
  The host's welcome (`welcome` claim, D043, revised D044) is applied here
  too, so the member finds it unread from the first day; the instance's own
  welcome (D030) waits for the first entry. Idempotent: the same claims twice
  change nothing more.
  """
  def sync_from_application(%Account{} = account, claims),
    do: apply_host_claims(account, claims, :sync)

  # Une seule façon d'appliquer ce que l'hôte dit d'un membre, à l'entrée
  # (laissez-passer) comme à la synchronisation (D040).
  defp apply_host_claims(%Account{} = account, %{"sub" => sub} = claims, mode)
       when mode in [:entry, :sync] do
    attrs = %{"name" => claims["name"], "email_address" => claims["email"]}
    profile = profile_from(claims)

    user =
      Repo.get_by(User, account_id: account.id, external_id: sub) ||
        unclaimed_by_email(account, claims["email"])

    # La bienvenue de l'hôte (D043, D044) : tant que le membre n'est jamais
    # venu, à l'entrée comme à la synchronisation — la première des deux
    # l'envoie, `welcomed_at` empêche la seconde ; elle tient lieu de celle
    # de l'instance (D030).
    bienvenue =
      if is_nil(user) or is_nil(user.last_authenticated_at),
        do: Kora.Bienvenue.de_l_hote(account.id, sub, claims["welcome"])

    Repo.transaction(fn ->
      case save_external(user, account, sub, attrs) do
        {:ok, user} ->
          user
          |> after_entry(profile, claims["rooms"] || [], mode, bienvenue)
          |> sync_avatar(claims["avatar"])

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
    |> bienvenue_de_l_hote(bienvenue, mode)
  end

  # Après la transaction : le message est diffusé une fois le membre écrit.
  # Refusé (blocage, expéditeur qui ne peut pas lui écrire), la bienvenue de
  # l'instance reprend la main à l'entrée ; à la synchronisation, elle attend
  # l'entrée, comme avant (D030 ne part jamais à la synchronisation).
  defp bienvenue_de_l_hote({:ok, user} = ok, {_expediteur, _texte} = bienvenue, mode) do
    case Kora.Bienvenue.envoyer_de_l_hote(user, bienvenue) do
      {:ok, _message} -> :ok
      {:error, :deja} -> :ok
      {:error, _raison} when mode == :entry -> souhaiter_bienvenue(Repo.reload!(user))
      {:error, _raison} -> :ok
    end

    ok
  end

  defp bienvenue_de_l_hote(result, _bienvenue, _mode), do: result

  defp save_external(nil, account, sub, attrs) do
    %User{account_id: account.id, external_id: sub}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  # Un compte rattaché puis désactivé a été retiré exprès : il reste dehors.
  defp save_external(%User{active: false, external_id: id}, _account, _sub, _attrs)
       when not is_nil(id),
       do: {:error, :inactive}

  # Un compte jamais rattaché — une invitation d'avant l'entrée par Patrimoware —
  # revient à la personne qui arrive avec la même adresse, même s'il avait été
  # désactivé au ménage : c'est Patrimoware qui décide désormais qui entre, et
  # il vient de signer son laissez-passer (D024).
  defp save_external(user, _account, sub, attrs) do
    user
    |> User.registration_changeset(attrs)
    |> Ecto.Changeset.change(external_id: sub, active: true)
    |> Repo.update()
  end

  # What the host says of the member: language, country, role (the host
  # decides who administers the club, D014), a few words about them (D015).
  defp profile_from(claims) do
    %{
      locale: room_locale(claims),
      country: if(valid_country?(claims["country"]), do: claims["country"]),
      role: if(claims["admin"] == true, do: "administrator", else: "member"),
      bio:
        if(is_binary(claims["bio"]), do: claims["bio"] |> String.trim() |> String.slice(0, 300)),
      # Absent means « not shared » : the number then leaves the card.
      properties_count: shared_count(claims["properties"])
    }
    |> Map.merge(host_badge(claims["badge"]))
    |> Map.put(:host_monogram, host_monogram(claims["monogram"]))
    |> Map.put(:short_name, short_name(claims["short_name"]))
    |> put_lang(claims)
  end

  # The language of the interface (D033): only when the host sends it, so a
  # host that never does (Patrimoware) keeps the French interface.
  defp put_lang(profile, %{"lang" => lang}) do
    if Kora.Locale.valid?(lang), do: Map.put(profile, :lang, lang), else: profile
  end

  defp put_lang(profile, _claims), do: profile

  # The language of the room names (D011); the interface language stands in
  # when the host sends only that.
  defp room_locale(claims) do
    cond do
      claims["locale"] in ~w(fr de) -> claims["locale"]
      Kora.Locale.valid?(claims["lang"]) -> claims["lang"]
      true -> "fr"
    end
  end

  defp valid_country?(code), do: is_binary(code) and code =~ ~r/^[A-Z]{2}$/

  @host_badge_kinds ~w(organizer ambassador)
  @host_badge_label_max 80

  # The status badge the host gives the member (D039): the claim is the whole
  # state, so anything but a known kind with a label clears it.
  defp host_badge(%{"kind" => kind, "label" => label})
       when kind in @host_badge_kinds and is_binary(label) do
    case badge_label(label) do
      "" -> no_host_badge()
      label -> %{host_badge_kind: kind, host_badge_label: label}
    end
  end

  defp host_badge(_), do: no_host_badge()

  defp no_host_badge, do: %{host_badge_kind: nil, host_badge_label: nil}

  defp badge_label(label), do: clean_text(label, @host_badge_label_max)

  # Texte brut venu de l'hôte : sans caractère de contrôle, espaces resserrés,
  # coupé à `max` caractères.
  defp clean_text(text, max) do
    text
    |> String.replace(~r/[[:cntrl:]]/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, max)
    |> String.trim_trailing()
  end

  @short_name_max 40

  @doc """
  The short name the host gives a member (D042), the one a mention inserts:
  « Awa » for « Awa · Famille Diallo ». Plain text, cleaned like the
  label of a badge — control characters dropped, spaces tightened, cut at
  40 characters. Blank, not a string or holding an « @ » (it would cut a
  mention in two): `nil`, and mentions keep the full name. Never refuses the
  pass.
  """
  def short_name(name) when is_binary(name) do
    case clean_text(name, @short_name_max) do
      "" -> nil
      name -> if String.contains?(name, "@"), do: nil, else: name
    end
  end

  def short_name(_), do: nil

  @letter ~r/^\p{L}\p{M}*$/u
  @hex_colour ~r/^#[0-9a-fA-F]{6}$/
  # Aucun guillemet, parenthèse, barre oblique inverse ni espace : l'adresse
  # finit dans un `url(...)` CSS.
  @pattern_url ~r/^https:\/\/[A-Za-z0-9.-]+(:[0-9]{1,5})?(\/[A-Za-z0-9\-._~\/%?=&+,;:@!$*]*)?$/
  @pattern_url_max 500

  @doc """
  The monogram the host draws for a member without a photo (D040), cleaned
  field by field: `letter` (one or two letters, nothing else), `bg` and `fg`
  (`#rrggbb`), `pattern` (an https address on a host of `:avatar_hosts`). A
  field that does not pass is dropped — Kora's own initials, colour or no
  pattern then stand in —, and nothing valid at all is `nil`. Never refuses
  the pass.
  """
  def host_monogram(%{} = monogram) do
    %{
      "letter" => monogram_letter(monogram["letter"]),
      "bg" => hex_colour(monogram["bg"]),
      "fg" => hex_colour(monogram["fg"]),
      "pattern" => pattern(monogram["pattern"])
    }
    |> Map.reject(fn {_k, v} -> is_nil(v) end)
    |> then(&if(&1 == %{}, do: nil, else: &1))
  end

  def host_monogram(_), do: nil

  defp monogram_letter(letter) when is_binary(letter) do
    graphemes = letter |> String.normalize(:nfc) |> String.graphemes()

    if graphemes != [] and length(graphemes) <= 2 and Enum.all?(graphemes, &(&1 =~ @letter)),
      do: Enum.join(graphemes),
      else: nil
  end

  defp monogram_letter(_), do: nil

  defp hex_colour(colour) when is_binary(colour),
    do: if(colour =~ @hex_colour, do: String.downcase(colour))

  defp hex_colour(_), do: nil

  defp pattern(url) when is_binary(url) do
    if String.length(url) <= @pattern_url_max and url =~ @pattern_url and
         FetchAvatar.allowed(url) == :ok,
       do: url
  end

  defp pattern(_), do: nil

  defp shared_count(n) when is_integer(n) and n >= 0 and n <= 999, do: n
  defp shared_count(_), do: nil

  # The profile first: whether the member administers the club decides
  # which rooms they are in.
  # Synchronisé sans venir (D040) : ni « dernière venue », ni bienvenue de
  # l'instance (D030) ; celle de l'hôte, oui (D044), après la transaction.
  defp after_entry(user, profile, rooms, mode, bienvenue_de_l_hote) do
    profile =
      if mode == :entry, do: Map.put(profile, :last_authenticated_at, now()), else: profile

    user = user |> Ecto.Changeset.change(profile) |> Repo.update!()

    Kora.Messaging.join_open_rooms(user)
    Kora.Messaging.sync_managed_rooms(user, rooms)
    if mode == :entry and is_nil(bienvenue_de_l_hote), do: souhaiter_bienvenue(user)
    user
  end

  # Une fois par membre, en arrière-plan : l'entrée au club n'attend pas (D030).
  defp souhaiter_bienvenue(%User{welcomed_at: nil, role: "member"} = user),
    do: Oban.insert!(Welcome.new(%{user_id: user.id}))

  defp souhaiter_bienvenue(_user), do: :ok

  # The photo lives in the host application; the club keeps a copy, fetched
  # in the background when its version changes (D015).
  defp sync_avatar(user, %{"url" => url, "version" => version})
       when is_binary(url) and is_binary(version) do
    if version != user.avatar_version do
      Oban.insert!(FetchAvatar.new(%{user_id: user.id, url: url, version: version}))
    end

    user
  end

  defp sync_avatar(%User{avatar_key: nil} = user, _), do: user

  defp sync_avatar(user, _none) do
    Kora.Uploads.delete(user.avatar_key)
    user |> Ecto.Changeset.change(avatar_key: nil, avatar_version: nil) |> Repo.update!()
  end

  # Par l'adresse, actif ou non, mais seulement s'il n'est rattaché à personne :
  # chercher parmi les seuls comptes actifs faisait tenter une seconde création
  # sur la même adresse, refusée par la base (D024).
  defp unclaimed_by_email(%Account{id: account_id}, email) when is_binary(email) do
    email = email |> String.trim() |> String.downcase()

    Repo.one(
      from u in User,
        where: u.account_id == ^account_id and u.email_address == ^email and is_nil(u.external_id)
    )
  end

  defp unclaimed_by_email(_, _), do: nil

  @doc """
  Efface un membre à la demande de l'application hôte, quand la personne
  supprime son compte (D025, droit à l'effacement).

  Ce qui la désigne disparaît : nom, adresse, présentation, pays, photo,
  nombre de biens, sessions, rattachement au compte de l'hôte. Ses messages
  restent dans les conversations, signés « Ancien membre » — les supprimer
  rendrait incompréhensibles les échanges des autres. Une suppression complète
  des messages se fait sur demande.

  Sans membre à ce nom (jamais venu au club), il n'y a rien à faire.
  """
  def erase_from_application(%Account{} = account, sub) when is_binary(sub) do
    case Repo.get_by(User, account_id: account.id, external_id: sub) do
      nil ->
        {:ok, :absent}

      user ->
        Repo.transaction(fn ->
          from(s in Session, where: s.user_id == ^user.id) |> Repo.delete_all()
          avatar = user.avatar_key

          user =
            user
            |> Ecto.Changeset.change(
              name: "Ancien membre",
              email_address: "parti-#{user.id}@kora.invalid",
              external_id: nil,
              active: false,
              bio: nil,
              country: nil,
              properties_count: nil,
              host_badge_kind: nil,
              host_badge_label: nil,
              host_monogram: nil,
              short_name: nil,
              avatar_key: nil,
              avatar_version: nil,
              notify_by_email: false
            )
            |> Repo.update!()

          {user, avatar}
        end)
        |> case do
          {:ok, {user, avatar}} ->
            # Le fichier après la base : une photo orpheline se rattrape, un
            # profil qui pointe vers un fichier effacé non.
            Kora.Uploads.delete(avatar)
            {:ok, user}

          erreur ->
            erreur
        end
    end
  end

  def make_admin(%User{} = user) do
    user |> Ecto.Changeset.change(role: "administrator") |> Repo.update()
  end

  def update_settings(%User{} = user, attrs) do
    user |> User.settings_changeset(attrs) |> Repo.update()
  end

  def change_settings(%User{} = user, attrs \\ %{}), do: User.settings_changeset(user, attrs)

  ## Sign-in

  @doc """
  Issues a sign-in and returns `{auth_token_id, raw_token, raw_code}`.

  Any earlier unused sign-in of the member is spent: only the latest e-mail
  works, which is what people expect when they ask twice.
  """
  def issue_sign_in(%User{} = user) do
    token = random_string(32)
    code = random_code()
    now = now()

    Repo.transaction(fn ->
      from(t in AuthToken, where: t.user_id == ^user.id and is_nil(t.used_at))
      |> Repo.update_all(set: [used_at: now])

      auth_token =
        Repo.insert!(%AuthToken{
          user_id: user.id,
          token_hash: hash(token),
          code_hash: hash(code),
          expires_at: DateTime.add(now, @token_validity_minutes, :minute)
        })

      {auth_token.id, token, code}
    end)
  end

  @doc "Redeems the link. `{:ok, user}` or `:error`, without saying why."
  def redeem_token(%Account{} = account, token) when is_binary(token) do
    now = now()

    query =
      from t in AuthToken,
        join: u in assoc(t, :user),
        where: t.token_hash == ^hash(token) and is_nil(t.used_at) and t.expires_at > ^now,
        where: u.account_id == ^account.id and u.active,
        select: {t, u}

    case Repo.one(query) do
      {auth_token, user} -> spend(auth_token, user)
      nil -> :error
    end
  end

  def redeem_token(_, _), do: :error

  @doc """
  Redeems the code typed on another device.

  `{:error, :attempts}` after #{@max_code_attempts} wrong codes: the sign-in is
  spent and a new e-mail is needed. A 6-digit code is only safe with a small
  number of tries.
  """
  def redeem_code(%Account{} = account, auth_token_id, code)
      when is_integer(auth_token_id) and is_binary(code) do
    code = String.replace(code, ~r/\s/, "")
    now = now()

    query =
      from t in AuthToken,
        join: u in assoc(t, :user),
        where: t.id == ^auth_token_id and is_nil(t.used_at) and t.expires_at > ^now,
        where: u.account_id == ^account.id and u.active,
        select: {t, u}

    case Repo.one(query) do
      nil -> {:error, :expired}
      {auth_token, user} -> check_code(auth_token, user, code)
    end
  end

  def redeem_code(_, _, _), do: {:error, :expired}

  defp check_code(auth_token, user, code) do
    attempts = auth_token.attempts + 1

    cond do
      Plug.Crypto.secure_compare(auth_token.code_hash, hash(code)) ->
        with :error <- spend(auth_token, user), do: {:error, :expired}

      attempts >= @max_code_attempts ->
        auth_token |> Ecto.Changeset.change(attempts: attempts, used_at: now()) |> Repo.update!()
        {:error, :attempts}

      true ->
        auth_token |> Ecto.Changeset.change(attempts: attempts) |> Repo.update!()
        {:error, :invalid}
    end
  end

  defp spend(auth_token, user) do
    now = now()

    # The condition on used_at makes a double click spend the link only once.
    case from(t in AuthToken, where: t.id == ^auth_token.id and is_nil(t.used_at))
         |> Repo.update_all(set: [used_at: now]) do
      {1, _} ->
        {:ok, user |> Ecto.Changeset.change(last_authenticated_at: now) |> Repo.update!()}

      {0, _} ->
        :error
    end
  end

  ## Sessions

  @doc "Opens a session and returns the raw token for the cookie."
  def create_session(%User{} = user, user_agent \\ nil) do
    token = random_string(32)

    Repo.insert!(%Session{
      user_id: user.id,
      token_hash: hash(token),
      user_agent: user_agent && String.slice(user_agent, 0, 255),
      last_active_at: now()
    })

    token
  end

  @doc "The member behind a session cookie, if the session and the member are still valid."
  def get_user_by_session_token(%Account{} = account, token) when is_binary(token) do
    query =
      from s in Session,
        join: u in assoc(s, :user),
        where: s.token_hash == ^hash(token),
        where: u.account_id == ^account.id and u.active,
        select: {s, u}

    case Repo.one(query) do
      {session, user} ->
        touch(session)
        user

      nil ->
        nil
    end
  end

  def get_user_by_session_token(_, _), do: nil

  defp touch(session) do
    if DateTime.diff(now(), session.last_active_at) > @session_touch_after_seconds do
      session |> Ecto.Changeset.change(last_active_at: now()) |> Repo.update()
    end
  end

  def delete_session(token) when is_binary(token) do
    from(s in Session, where: s.token_hash == ^hash(token)) |> Repo.delete_all()
    :ok
  end

  def delete_session(_), do: :ok

  ## Helpers

  defp hash(value), do: :crypto.hash(:sha256, value)

  defp random_string(bytes),
    do: bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp random_code do
    <<n::unsigned-32>> = :crypto.strong_rand_bytes(4)
    n |> rem(1_000_000) |> Integer.to_string() |> String.pad_leading(6, "0")
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
