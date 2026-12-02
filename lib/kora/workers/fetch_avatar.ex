defmodule Kora.Workers.FetchAvatar do
  @moduledoc """
  Copies a member's photo from the host application (D015).

  Only from the hosts in `:avatar_hosts` (the host's storage), over HTTPS,
  2 MB at most, and only if the bytes are an image: a signed pass cannot turn
  the club into a fetcher of arbitrary addresses.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Kora.{Accounts, Repo, Uploads}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id, "url" => url, "version" => version}}) do
    with %Accounts.User{} = user <- Repo.get(Accounts.User, user_id),
         :ok <- allowed(url),
         {:ok, %Req.Response{status: 200, body: bytes}} when is_binary(bytes) <-
           Req.get(url, receive_timeout: 5_000, retry: false, redirect: false, decode_body: false),
         prefix = "avatars/#{user.id}-#{:erlang.phash2(version)}",
         {:ok, key, _type} <- Uploads.store_bytes(bytes, prefix) do
      if user.avatar_key && user.avatar_key != key, do: Uploads.delete(user.avatar_key)
      user |> Ecto.Changeset.change(avatar_key: key, avatar_version: version) |> Repo.update!()
      :ok
    else
      nil -> :ok
      {:error, :host} -> {:cancel, :host}
      {:error, :not_an_image} -> {:cancel, :not_an_image}
      other -> {:error, other}
    end
  end

  @doc false
  def allowed(url) do
    uri = URI.parse(url)
    hosts = Application.get_env(:kora, :avatar_hosts, [])
    if uri.scheme == "https" and uri.host in hosts, do: :ok, else: {:error, :host}
  end
end
