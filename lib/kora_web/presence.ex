defmodule KoraWeb.Presence do
  @moduledoc "Who has the community open right now. Used to spare them an e-mail."
  use Phoenix.Presence, otp_app: :kora, pubsub_server: Kora.PubSub

  alias Kora.Accounts.{Account, User}

  def topic(%Account{id: id}), do: "presence:account:#{id}"

  def track_user(pid, %Account{} = account, %User{} = user),
    do: track(pid, topic(account), Integer.to_string(user.id), %{})

  def online_user_ids(%Account{} = account) do
    account
    |> topic()
    |> list()
    |> Map.keys()
    |> MapSet.new(&String.to_integer/1)
  end
end
