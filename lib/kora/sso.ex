defmodule Kora.Sso do
  @moduledoc """
  Entering the community from the application that hosts it (D010).

  The application (Patrimoware) already knows who the member is. It signs a
  short-lived pass, posts it to `/sso` inside the page where the community is
  shown, and the member is in — no e-mail, no code.

  The pass is `base64url(json) . base64url(hmac_sha256(secret, base64url(json)))`:

      %{"v" => 1, "sub" => "<id in the application>", "email" => "...",
        "name" => "...",
        "rooms" => [%{"key" => "...", "name" => "...", "position" => 10, "archived" => false,
                      "members_visible" => true, "description" => "...",
                      "moderator" => true}],
        "lang" => "de", "iat" => unix, "exp" => unix, "jti" => "<unique>"}

  Optional claims, read at each entry: `"locale"` (`fr` | `de`, the language
  of the room names, D011), `"lang"` (`fr` | `en` | `de` | `it`, the language
  of the interface and of the e-mails, D033), `"country"`, `"admin"`, `"bio"`,
  `"properties"`, `"avatar"`. Without `"lang"` the member keeps the language
  they had — French unless a pass once said otherwise —, so a host that never
  sends it keeps a French interface; an unknown value is ignored. With
  `"lang"` but no `"locale"`, the room names follow `"lang"`.

  Optional claim `"badge"` (D039): the status the host gives the member,
  shown as a small round badge at the bottom of their photo everywhere it
  appears —

      "badge" => %{"kind" => "organizer" | "ambassador",
                   "label" => "Organise des rencontres"}

  `"kind"` picks the colour and the icon (`organizer`: a calendar on forest
  green; `ambassador`: an award on brick red); `"label"` is the text of the
  tooltip and of the photo's accessible name, already translated by the host
  into the member's language — plain text, control characters dropped,
  spaces tightened, cut at 80 characters. One badge per member: the host
  chooses which one (Kwemou: ambassador before organizer). Read at every
  entry, it is the whole state: absent, `null`, an unknown `"kind"` or a
  missing or blank `"label"` — no badge, and a badge given before goes away.
  Never refuses the pass. A host that never sends it sees no change.

  Optional claim `"monogram"` (D040): how to draw a member who has no photo —

      "monogram" => %{"letter" => "A", "bg" => "#c67139", "fg" => "#201e1d",
                      "pattern" => "https://kwemou.com/brand/trame-terre.svg"}

  `"letter"` (one or two letters, nothing else) in `"fg"` on `"bg"`
  (`#rrggbb` only), with `"pattern"` repeated behind it (an https address on
  a host of `KORA_AVATAR_HOSTS`, at about 86 % of the circle), in the
  heading font of the instance. Each field is checked on its own and a field
  that does not pass is dropped: Kora's initials, palette colour, white text
  or no pattern stand in. Read at every entry and every sync, it is the whole
  state: absent or `null`, Kora's initials come back. Erased with the member.
  Never refuses the pass. Without it, the initials are the first letters of
  the first two words of the name, letters only: a word without a letter
  (« · » in « Awa · Famille Diallo ») ends the name — « A ».

  Optional claim `"short_name"` (D042): what the member is called in short,
  the text an `@` mention inserts —

      "short_name" => "Awa"

  so that choosing « Awa · Famille Diallo » in the `@` list writes
  « @Awa ». Plain text, cleaned like the label of a badge: control
  characters dropped, spaces tightened, cut at 40 characters; blank, not a
  string or holding an « @ »: no short name. Read at every entry and every
  sync, it is the whole state: absent or `null`, it goes away. Erased with
  the member. Never refuses the pass. The `@` list still shows the full name
  (with the photo); the short name is inserted only while no other member
  the writer can name in that room bears it, as a short or a full name
  (ignoring case) — two Awa in a room: the full name is inserted, and a
  bare « @Awa » names nobody. A mention by the full name always works. A
  host that never sends it sees no change.

  Optional claim `"welcome"` (D043, D044): a private welcome from someone
  the host chooses, as soon as the member exists in the instance —

      "welcome" => %{"from" => "<sub of the sender at the host>",
                     "text" => "Bonjour Awa,\\n\\nbienvenue sur Baraza…"}

  `"from"` must be the `sub` of an active member the instance already knows
  (come or synchronised), other than the member; `"text"` is the final plain
  text, already personalised and translated by the host: line endings become
  `\\n`, control characters other than line breaks are dropped, it is trimmed
  and cut at 2000 characters; blank, it is ignored. Applied by an entry and
  by a sync (`POST /api/synchro`) alike, while the member has never come
  (new, or `last_authenticated_at` empty): whichever comes first, Kora opens
  or finds their private conversation with the sender and posts the text in
  the sender's name, like any private message: unread for the member, at the
  top of their list, counted by `/api/non-lus` before their first visit.
  Once per member, for ever (`welcomed_at`, shared with the instance's own
  welcome, D030, which it replaces): a later sync, a later entry or another
  text sends nothing; a member who had already come before the host sent it
  never gets it. Anything invalid is ignored, never refuses the pass. A host that
  never sends it sees no change.

  Each room may carry `"archived" => true` (D034): the member keeps it in
  their list, reads it, searches it and opens its attachments, but nobody
  writes in it any more — no message, reaction, edit, pin or attachment;
  only a community administrator, or a moderator of the room (D037), may
  still delete a message (moderation) —,
  refused by the server and not only hidden, and a banner says so. Absent or
  `false`, the room is a normal one, and a room archived before comes back to
  life. Kora records the moment of the first pass that archived it
  (`rooms.archived_at`). `KORA_ARCHIVE_READABLE_DAYS` later (unset: never),
  the room is retired: every membership ends, administrators' included, and
  no route of the interface or of the host API reaches it; a pass that still
  names it is ignored for that room — never reopened, never recreated. Its
  messages and files are not deleted: they stay in the database, for the
  operators only. Archived rooms never count in `/api/non-lus`. A host that
  never sends the field sees no change.

  Each room may also carry `"members_visible"`, a boolean (D036). `true`: the
  active members of the room see one another from their first visit, without
  having written there — in the room's panel (and who among them is online),
  in the `@` mentions, and as people one may write to privately, as long as
  both still share that room. Blocks and the refusal of private messages
  still apply; an archived room keeps the setting. Absent or `false`: the rule
  of D015, someone is seen once they write in a room one shares (a host that
  never sends the field sees no change). Read at every pass, like the name:
  the last pass decides. Kwemou sends it for the kibaraza of an event, not for
  the country or city ones. `null` counts as absent; any other value refuses
  the pass (`:malformed`).

  Each room may carry `"description"`, a string or `null` (D037). **The key
  present** — even `null` or empty — makes the description the host's: Kora
  replaces it at every pass (the last pass decides; `null` or blank: no
  description), shows « Description tenue par <host> » and refuses any edit,
  the team's included, on the server and not only on screen. Plain text: never
  read as HTML (escaped on display); control characters dropped, spaces and
  blank lines tightened, cut at 200 characters on a word boundary with « … »
  rather than refusing the pass. `"descriptions"` (`%{"en" => "...", "de" =>
  "..."}`, optional) translates it for members of those languages, as
  `"names"` translates the name (D011); without a translation, the
  `"description"` shows. **The key absent**: the description stays the
  team's, editable in the room's panel (D016) — a host that never sends it
  sees no change; a room the host gave up keeps its last text and becomes
  editable again. Kwemou sends the short description written by the
  organiser of the event. Any other type than a string or `null` refuses the
  pass (`:malformed`).

  Each room may carry `"moderator"`, a boolean (D037): `true`, the member
  moderates this room — and only this one. Stored on the membership and set
  again at every pass: absent, `null` or `false`, the member is no longer a
  moderator; leaving the room's list ends it at once. In their room, a
  moderator has the team's room powers: delete any message (also in an
  archived room) except a message of the team, mark a message handled, pin
  and unpin (not over a pin of the team), edit the description unless the
  host owns it, see the number of members and every member of the room in
  its panel, and be seen and mentioned there like the team, with a discreet
  « modérateur » badge. Everything that concerns the whole community stays
  with the team: members, statistics, idle rooms, Announcements, the
  administrator role. Kwemou sends it for the organisers of an event in its
  kibaraza, and later for an ambassador in the kibaraza of their country.
  Any other value refuses the pass (`:malformed`).

  It is refused if the signature is wrong, if it expires in more than two
  minutes (a pass is minted for immediate use), if it has expired, if its
  `jti` has already served, or if it carries an `"aud"` (a request of the
  host is never a pass). It travels in a POST body, never in an address:
  it carries an e-mail address.

  ## Requests of the host's back end (D017, D025, D040)

  Signed the same way, with the same secret, each for its own audience
  `"aud"`, at most two minutes long, `jti` used once; JSON body
  `{"token": "..."}`, answer in JSON, `403 {"error": "refused"}` otherwise:

    * `POST /api/non-lus`, `aud: "unread"` (`v`, `sub`, `exp`, `jti`) →
      `{"rooms": n, "member": bool}`; `member` is true once the person has
      entered at least once.
    * `POST /api/depart`, `aud: "leave"` → `{"erased": bool}` (D025).
    * `POST /api/synchro`, `aud: "sync"` (D040) → `{"ok": true}`. Exactly
      the claims of a pass (`sub`, `email`, `name`, `locale`, `lang`,
      `country`, `admin`, `bio`, `properties`, `avatar`, `badge`,
      `monogram`, `short_name`, `welcome`, `rooms`…) plus `"aud" => "sync"`, checked like a pass
      (`verify_sync/3`). The member is created or updated and joins or
      leaves their rooms with the very code of an entry
      (`Kora.Accounts.sync_from_application/2`), but no session opens, no
      « last visit » is written and the instance's own welcome (D030) is
      not sent; the host's `welcome` is applied, once (D044). Idempotent. A
      member synchronised and never come is already in their rooms: seen in
      a `members_visible` room, mentionable there, counted in
      `/api/non-lus`; they get no e-mail digest before their first entry.
      A sync token posted to `/sso` is refused, a pass posted here too.
  """
  import Ecto.Query

  alias Kora.Repo

  @max_lifetime 120
  @nonce_retention_seconds 24 * 3600

  @type claims :: %{required(String.t()) => term()}

  @doc "Checks a pass. `{:ok, claims}` or `{:error, reason}`, the reason for the logs only."
  @spec verify(String.t() | nil, String.t() | nil, integer()) :: {:ok, claims} | {:error, atom()}
  def verify(token, secret, now \\ System.os_time(:second))

  def verify(token, secret, now) when is_binary(token) and is_binary(secret) and secret != "" do
    with [payload, signature] <- String.split(token, ".", parts: 2),
         {:ok, signature} <- Base.url_decode64(signature, padding: false),
         true <-
           Plug.Crypto.secure_compare(signature, sign(payload, secret)) || {:error, :signature},
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, claims} <- Jason.decode(json),
         :ok <- check_claims(claims, now),
         :ok <- spend(claims["jti"]) do
      {:ok, claims}
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :malformed}
    end
  end

  def verify(_, _, _), do: {:error, :not_configured}

  @doc """
  Checks a request of the host's back end (D017): `aud` names what it may ask
  (`"unread"`, `"leave"`), and a sign-in pass — which has no `aud` — is refused here, as
  an API request, which carries no e-mail, is refused at the sign-in.
  """
  def verify_api(token, secret, aud, now \\ System.os_time(:second)) do
    with {:ok, claims} <- decode(token, secret),
         %{"v" => 1, "aud" => ^aud, "sub" => sub} when is_binary(sub) and sub != "" <- claims,
         :ok <- check_lifetime(claims, now),
         :ok <- spend(claims["jti"]) do
      {:ok, claims}
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :malformed}
    end
  end

  @doc """
  Checks a synchronisation request of the host's back end (D040): the claims
  of a sign-in pass — identity, profile, rooms — with `"aud" => "sync"`. Same
  rules as a pass (signature, two minutes at most, single-use `jti`, rooms
  well formed); it creates or updates the member and their rooms, never a
  session.
  """
  def verify_sync(token, secret, now \\ System.os_time(:second)) do
    with {:ok, claims} <- decode(token, secret),
         %{"aud" => "sync"} <- claims,
         :ok <- claims |> Map.delete("aud") |> check_claims(now),
         :ok <- spend(claims["jti"]) do
      {:ok, claims}
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :malformed}
    end
  end

  defp decode(token, secret) when is_binary(token) and is_binary(secret) and secret != "" do
    with [payload, signature] <- String.split(token, ".", parts: 2),
         {:ok, signature} <- Base.url_decode64(signature, padding: false),
         true <-
           Plug.Crypto.secure_compare(signature, sign(payload, secret)) || {:error, :signature},
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, claims} when is_map(claims) <- Jason.decode(json) do
      {:ok, claims}
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :malformed}
    end
  end

  defp decode(_, _), do: {:error, :not_configured}

  defp check_lifetime(%{"exp" => exp, "jti" => jti}, now)
       when is_integer(exp) and is_binary(jti) do
    cond do
      exp < now -> {:error, :expired}
      exp > now + @max_lifetime -> {:error, :too_long}
      true -> :ok
    end
  end

  defp check_lifetime(_, _), do: {:error, :malformed}

  @doc "Signs a payload. Used by tests; the application signs on its side."
  def sign(payload, secret), do: :crypto.mac(:hmac, :sha256, secret, payload)

  def encode(claims, secret) do
    payload = claims |> Jason.encode!() |> Base.url_encode64(padding: false)
    payload <> "." <> Base.url_encode64(sign(payload, secret), padding: false)
  end

  # Un laissez-passer d'entrée n'a pas d'audience : une requête de l'hôte —
  # une synchronisation (D040) porte pourtant une adresse et des salons — n'ouvre
  # jamais de session.
  defp check_claims(%{"aud" => _}, _now), do: {:error, :audience}

  defp check_claims(%{"v" => 1} = claims, now) do
    cond do
      not identity?(claims) -> {:error, :malformed}
      not is_integer(claims["exp"]) or not is_binary(claims["jti"]) -> {:error, :malformed}
      claims["exp"] < now -> {:error, :expired}
      claims["exp"] > now + @max_lifetime -> {:error, :too_long}
      not valid_rooms?(claims["rooms"]) -> {:error, :malformed}
      true -> :ok
    end
  end

  defp check_claims(_, _), do: {:error, :malformed}

  defp identity?(%{"sub" => sub, "email" => email, "name" => name}),
    do: is_binary(sub) and sub != "" and is_binary(email) and is_binary(name)

  defp identity?(_), do: false

  defp valid_rooms?(rooms) when is_list(rooms) do
    Enum.all?(rooms, fn
      %{"key" => key, "name" => name} = room when is_binary(key) and is_binary(name) ->
        Map.get(room, "members_visible") in [nil, true, false] and
          Map.get(room, "moderator") in [nil, true, false] and
          (is_nil(room["description"]) or is_binary(room["description"])) and
          (is_nil(room["descriptions"]) or is_map(room["descriptions"]))

      _ ->
        false
    end)
  end

  defp valid_rooms?(_), do: false

  defp spend(jti) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    cutoff = DateTime.add(now, -@nonce_retention_seconds, :second)
    from(n in "sso_nonces", where: n.inserted_at < ^cutoff) |> Repo.delete_all()

    case Repo.insert_all("sso_nonces", [%{jti: jti, inserted_at: now}], on_conflict: :nothing) do
      {1, _} -> :ok
      {0, _} -> {:error, :replayed}
    end
  end
end
