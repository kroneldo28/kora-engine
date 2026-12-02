defmodule Kora.Pulsation do
  @moduledoc """
  Heartbeats for the monitoring service (Patrimoware DEC-064): a scheduled task
  pings an address at the end of a successful run, and the service alerts when
  the pings stop. One address per task, from the environment; none configured,
  no ping. A ping that fails is logged and nothing more — it never fails the
  task it reports on.
  """
  require Logger

  @doc "Pings the heartbeat of `task` (`:digest`), if one is configured."
  def pulser(task) do
    case Application.get_env(:kora, :heartbeats, %{})[task] do
      url when is_binary(url) and url != "" -> ping(task, url)
      _ -> :ok
    end
  end

  defp ping(task, url) do
    options =
      Keyword.merge(
        [receive_timeout: 5_000, retry: false],
        Application.get_env(:kora, :pulsation_req, [])
      )

    case Req.get(url, options) do
      {:ok, %{status: status}} when status in 200..299 ->
        :ok

      {:ok, %{status: status}} ->
        Logger.error("[pulsation] #{task} : le service a répondu #{status}")

      {:error, error} ->
        Logger.error("[pulsation] #{task} non envoyée : #{Exception.message(error)}")
    end

    :ok
  rescue
    error ->
      Logger.error("[pulsation] #{task} non envoyée : #{Exception.message(error)}")
      :ok
  end
end
