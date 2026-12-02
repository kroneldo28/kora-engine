defmodule Kora.Workers.Housekeeping do
  @moduledoc """
  Every night (Oban cron): ends the months of grace, puts ownerless rooms to
  sleep (D015), retires the rooms archived for longer than they stay
  readable (D034).
  """
  use Oban.Worker, queue: :default, max_attempts: 3, unique: [period: 3600]

  @impl Oban.Worker
  def perform(_job), do: Kora.Messaging.housekeeping()
end
