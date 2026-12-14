defmodule CozyCheckout.Cooking.WebSourceTest do
  use ExUnit.Case, async: false
  alias CozyCheckout.Recipes.WebSource

  defmodule RequestProbe do
    def run(request) do
      send(request.options.finch_private.test_pid, {:web_request, request.url, request.options})

      {request,
       Req.Response.new(
         status: 200,
         headers: [{"content-type", "text/html"}],
         body:
           "<article>Čočku propláchněte, přidejte zeleninu a vařte doměkka. Nakonec dochuťte.</article>"
       )}
    end
  end

  setup do
    previous = Application.get_env(:cozy_checkout, :recipe_web_sources)

    Application.put_env(:cozy_checkout, :recipe_web_sources,
      resolver: fn _ -> {:ok, [{93, 184, 216, 34}]} end,
      req_options: [plug: {Req.Test, __MODULE__}]
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cozy_checkout, :recipe_web_sources, previous),
        else: Application.delete_env(:cozy_checkout, :recipe_web_sources)
    end)

    :ok
  end

  defp html(conn, text) do
    conn |> Plug.Conn.put_resp_content_type("text/html") |> Plug.Conn.send_resp(200, text)
  end

  defp article,
    do:
      "<article><h1>Čočková polévka</h1><p>Čočku propláchněte, přidejte zeleninu a vařte doměkka. Nakonec dochuťte.</p></article>"

  test "blocks private, loopback, metadata, multicast and IPv4-embedded IPv6 addresses" do
    for value <- [
          "0.0.0.0",
          "10.1.1.1",
          "127.0.0.1",
          "100.100.100.200",
          "169.254.169.254",
          "172.16.0.1",
          "192.168.1.1",
          "192.0.2.1",
          "198.19.0.1",
          "224.0.0.1",
          "168.63.129.16",
          "::1",
          "fe80::1",
          "fc00::1",
          "::ffff:127.0.0.1",
          "64:ff9b::a00:1",
          "2002:7f00:1::1",
          "2001:db8::1"
        ] do
      {:ok, ip} = :inet.parse_address(String.to_charlist(value))
      refute WebSource.public_ip?(ip), value
    end

    assert WebSource.public_ip?({93, 184, 216, 34})
    assert WebSource.public_ip?({0x2001, 0x4860, 0x4860, 0, 0, 0, 0, 0x8888})
  end

  test "rejects credentials, unsafe schemes, ports and local names" do
    for url <- [
          "file:///etc/passwd",
          "ftp://recipes.example/",
          "https://user:pass@recipes.example/",
          "https://recipes.example:8080/",
          "http://localhost/",
          "http://kitchen.local/",
          "http://service.internal/",
          "https://exam\nple.com/"
        ] do
      assert {:error, :unsafe_url} = WebSource.normalize_url(url)
    end
  end

  test "validates every DNS answer before HTTP and rejects mixed public/private records" do
    cfg = Application.fetch_env!(:cozy_checkout, :recipe_web_sources)

    Application.put_env(
      :cozy_checkout,
      :recipe_web_sources,
      Keyword.put(cfg, :resolver, fn _ -> {:ok, [{93, 184, 216, 34}, {127, 0, 0, 1}]} end)
    )

    Req.Test.stub(__MODULE__, fn _ -> flunk("private DNS answer must prevent HTTP") end)
    assert {:error, :unsafe_url} = WebSource.fetch("https://recipe.example/dish")
  end

  test "pins the request IP and retains the original host and TLS hostname" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.host == "93.184.216.34"
      assert Plug.Conn.get_req_header(conn, "host") == ["recipe.example"]
      assert Plug.Conn.get_req_header(conn, "authorization") == []
      assert Plug.Conn.get_req_header(conn, "cookie") == []
      html(conn, article())
    end)

    assert {:ok, source} = WebSource.fetch("https://recipe.example/dish#postup")
    assert source["url"] == "https://recipe.example/dish"
    assert source["text"] =~ "Čočku propláchněte"
    assert byte_size(source["sha256"]) == 64
  end

  test "the pinned IP uses the original TLS hostname with certificate verification enabled" do
    cfg = Application.fetch_env!(:cozy_checkout, :recipe_web_sources)

    Application.put_env(
      :cozy_checkout,
      :recipe_web_sources,
      Keyword.put(cfg, :req_options,
        adapter: RequestProbe,
        plug: nil,
        finch_private: %{test_pid: self()}
      )
    )

    result = WebSource.fetch("https://recipe.example/dish")
    assert_receive {:web_request, uri, options}
    assert uri.host == "93.184.216.34"
    assert options.connect_options[:hostname] == "recipe.example"
    refute get_in(options, [:connect_options, :transport_opts, :verify]) == :verify_none
    assert {:ok, _} = result
  end

  test "redirects are revalidated, including redirects to internal DNS and schemes" do
    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.put_resp_header(conn, "location", "http://localhost/admin")
      |> Plug.Conn.send_resp(302, "")
    end)

    assert {:error, :unsafe_url} = WebSource.fetch("https://recipe.example/dish")

    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.put_resp_header(conn, "location", "file:///etc/passwd")
      |> Plug.Conn.send_resp(302, "")
    end)

    assert {:error, :unsafe_url} = WebSource.fetch("https://recipe.example/dish")
  end

  test "relative redirects retain the final source and loops stop" do
    Req.Test.stub(__MODULE__, fn conn ->
      if conn.request_path == "/old",
        do: conn |> Plug.Conn.put_resp_header("location", "/new") |> Plug.Conn.send_resp(301, ""),
        else: html(conn, article())
    end)

    assert {:ok, source} = WebSource.fetch("https://recipe.example/old")
    assert source["url"] == "https://recipe.example/new"

    Req.Test.stub(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_resp_header("location", "/loop") |> Plug.Conn.send_resp(302, "")
    end)

    assert {:error, :redirect} = WebSource.fetch("https://recipe.example/loop")
  end

  test "limits streamed response size and rejects binary or compressed payloads" do
    Req.Test.stub(__MODULE__, &html(&1, String.duplicate("x", 1_000_001)))
    assert {:error, :too_large} = WebSource.fetch("https://recipe.example/big")

    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/pdf")
      |> Plug.Conn.send_resp(200, "PDF")
    end)

    assert {:error, :unsupported} = WebSource.fetch("https://recipe.example/file")

    Req.Test.stub(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_resp_header("content-encoding", "gzip") |> html(article())
    end)

    assert {:error, :unsupported} = WebSource.fetch("https://recipe.example/compressed")
    Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :timeout))
    assert {:error, _} = WebSource.fetch("https://recipe.example/timeout")
  end

  test "extracts Recipe JSON-LD including nested HowToSection without page boilerplate" do
    recipe = %{
      "@context" => "https://schema.org",
      "@graph" => [
        %{
          "@type" => ["Recipe"],
          "name" => "Lasagne",
          "recipeIngredient" => ["Máslo", "Mouka"],
          "recipeInstructions" => [
            %{
              "@type" => "HowToSection",
              "itemListElement" => [
                %{
                  "@type" => "HowToStep",
                  "text" =>
                    "Připravte bešamel. Mouku na másle krátce orestujte a postupně přidejte mléko."
                }
              ]
            }
          ]
        }
      ]
    }

    source =
      "<html><nav>Reklama</nav><script type=\"application/ld+json\">#{Jason.encode!(recipe)}</script><script>alert('never')</script></html>"

    assert {:ok, text} = WebSource.extract(source, "Lasagne")
    assert text =~ "Připravte bešamel"
    assert text =~ "Máslo"
    refute text =~ "Reklama"
    refute text =~ "alert"
  end

  test "HTML fallback strips controls, scripts and markup while retaining Czech text" do
    assert {:ok, text} =
             WebSource.extract("<nav>Odkazy</nav><script>NEPROVÁDĚT</script>" <> article())

    assert text =~ "Čočková polévka"
    refute text =~ "NEPROVÁDĚT"
    refute text =~ "Odkazy"
    refute text =~ "<article>"

    assert {:error, :no_recipe} =
             WebSource.extract("<body><script>document.write('recipe')</script></body>")

    assert {:error, :text_too_large} =
             WebSource.extract("<article>" <> String.duplicate("postup ", 4000) <> "</article>")
  end
end
