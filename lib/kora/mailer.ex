defmodule Kora.Mailer do
  use Swoosh.Mailer, otp_app: :kora
end

defmodule Kora.Mailer.NotConfigured do
  @moduledoc "The adapter of a deployment without an e-mail key: every sending fails, visibly."
  use Swoosh.Adapter

  @impl true
  def deliver(_email, _config), do: {:error, :mailer_not_configured}
end
