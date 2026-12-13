defmodule FLAMEGigalixirBackendTest do
  use ExUnit.Case
  doctest FLAMEGigalixirBackend

  alias FLAME.Runner

  def new({backend, opts}) do
    Runner.new(backend: {backend, Keyword.merge([terminator_sup: __MODULE__], opts)})
  end

  setup do
    Application.delete_env(:flame, :backend)
    Application.delete_env(:flame, FLAMEGigalixirBackend)
  end

  test "explicit backend" do
    assert_raise ArgumentError, ~r/missing :token/, fn ->
      new({FLAMEGigalixirBackend, []})
    end

    assert_raise ArgumentError, ~r/missing :app/, fn ->
      new({FLAMEGigalixirBackend, token: "123"})
    end

    assert_raise ArgumentError, ~r/missing :app/, fn ->
      new({FLAMEGigalixirBackend, token: "123"})
    end

    assert new({FLAMEGigalixirBackend, token: "123", app: "app"})
  end

  test "extended opts" do
    opts = [
      token: "123",
      app: "app",
      host: "foo.local",
      env: %{one: 1},
      size: 1.0,
      max_runtime: 45
    ]

    runner = new({FLAMEGigalixirBackend, opts})
    assert {:ok, init} = runner.backend_init
    assert init.host == "foo.local"
    assert init.size == 1.0
    assert init.max_runtime == 45

    assert %{
             one: 1,
             FLAME_PARENT: _,
             PHX_SERVER: "false"
           } = init.env
  end

  test "global configured backend" do
    assert_raise ArgumentError, ~r/missing :token/, fn ->
      Application.put_env(:flame, FLAMEGigalixirBackend, [])
      Runner.new(backend: FLAMEGigalixirBackend)
    end

    assert_raise ArgumentError, ~r/missing :app/, fn ->
      Application.put_env(:flame, FLAMEGigalixirBackend, token: "123")
      Runner.new(backend: FLAMEGigalixirBackend)
    end

    Application.put_env(:flame, :backend, FLAMEGigalixirBackend)
    Application.put_env(:flame, FLAMEGigalixirBackend, token: "123", app: "app")

    assert Runner.new(backend: FLAMEGigalixirBackend)
  end

  describe "http_post!/3" do
    defp serve_once(response) do
      {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listen)
      parent = self()

      Task.start_link(fn ->
        {:ok, sock} = :gen_tcp.accept(listen)
        {:ok, req} = :gen_tcp.recv(sock, 0, 5_000)
        send(parent, {:request, req})
        :gen_tcp.send(sock, response)
        :gen_tcp.close(sock)
      end)

      {listen, port}
    end

    defp post_opts do
      [
        content_type: "application/json",
        headers: [{"Authorization", "Basic c2VjcmV0LWNyZWRlbnRpYWw="}],
        connect_timeout: 1_000,
        body: "{}"
      ]
    end

    test "error on a bad status holds no credentials and the request sends a user agent" do
      {listen, port} =
        serve_once("HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\n\r\n")

      error =
        assert_raise RuntimeError, fn ->
          FLAMEGigalixirBackend.http_post!("http://127.0.0.1:#{port}/x", 0, post_opts())
        end

      :gen_tcp.close(listen)
      refute error.message =~ "Authorization"
      refute error.message =~ "c2VjcmV0LWNyZWRlbnRpYWw="

      assert_receive {:request, req}
      version = Mix.Project.config()[:version]
      assert req =~ "user-agent: GigalixirFLAME/#{version}\r\n"
    end

    test "error on a connection failure holds no credentials" do
      {listen, port} = serve_once("")
      :gen_tcp.close(listen)

      error =
        assert_raise RuntimeError, fn ->
          FLAMEGigalixirBackend.http_post!("http://127.0.0.1:#{port}/x", 0, post_opts())
        end

      refute error.message =~ "Authorization"
      refute error.message =~ "c2VjcmV0LWNyZWRlbnRpYWw="
    end
  end
end
