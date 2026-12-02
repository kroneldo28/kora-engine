defmodule Kora.PulsationTest do
  # Changes the application environment: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  setup do
    Application.put_env(:kora, :pulsation_req, plug: {Req.Test, Kora.Pulsation})

    on_exit(fn ->
      Application.delete_env(:kora, :pulsation_req)
      Application.delete_env(:kora, :heartbeats)
    end)
  end

  test "no address configured: no ping" do
    Req.Test.stub(Kora.Pulsation, fn _conn -> flunk("pinged without an address") end)
    Application.put_env(:kora, :heartbeats, %{digest: nil})
    assert Kora.Pulsation.pulser(:digest) == :ok
  end

  test "an address: one ping" do
    test = self()

    Req.Test.stub(Kora.Pulsation, fn conn ->
      send(test, {:ping, conn.request_path})
      Plug.Conn.send_resp(conn, 200, "OK")
    end)

    Application.put_env(:kora, :heartbeats, %{digest: "https://heartbeat.example/m1-abc"})
    assert Kora.Pulsation.pulser(:digest) == :ok
    assert_received {:ping, "/m1-abc"}
  end

  test "the service fails: logged, never raised" do
    Req.Test.stub(Kora.Pulsation, fn conn -> Plug.Conn.send_resp(conn, 500, "") end)
    Application.put_env(:kora, :heartbeats, %{digest: "https://heartbeat.example/m1-abc"})

    log = capture_log(fn -> assert Kora.Pulsation.pulser(:digest) == :ok end)
    assert log =~ "digest : le service a répondu 500"
  end
end
