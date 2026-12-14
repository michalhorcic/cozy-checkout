defmodule CozyCheckout.Recipes.WebSource do
  @moduledoc "Bounded public-page reader. DNS results are checked and the connection is pinned to one public IP."
  import Bitwise
  @max_bytes 1_000_000
  @max_text 24_000
  @redirects [301, 302, 303, 307, 308]
  @blocked_v4 [
    {{0, 0, 0, 0}, 8},
    {{10, 0, 0, 0}, 8},
    {{100, 64, 0, 0}, 10},
    {{127, 0, 0, 0}, 8},
    {{169, 254, 0, 0}, 16},
    {{172, 16, 0, 0}, 12},
    {{192, 0, 0, 0}, 24},
    {{192, 0, 2, 0}, 24},
    {{192, 88, 99, 0}, 24},
    {{192, 168, 0, 0}, 16},
    {{198, 18, 0, 0}, 15},
    {{198, 51, 100, 0}, 24},
    {{203, 0, 113, 0}, 24},
    {{224, 0, 0, 0}, 4},
    {{240, 0, 0, 0}, 4},
    {{168, 63, 129, 16}, 32}
  ]

  def config, do: Application.get_env(:cozy_checkout, :recipe_web_sources, [])

  def normalize_url(value) when is_binary(value) and byte_size(value) <= 2048 do
    uri = URI.parse(String.trim(value))

    with true <- not Regex.match?(~r/[\x00-\x20\x7f\\]/, String.trim(value)),
         true <- uri.scheme in ["https", "http"] and is_binary(uri.host),
         true <- Regex.match?(~r/^[a-zA-Z0-9.:-]+$/, uri.host),
         true <- uri.userinfo == nil and uri.port == if(uri.scheme == "https", do: 443, else: 80),
         false <- local_name?(uri.host) do
      {:ok, URI.to_string(%{uri | fragment: nil})}
    else
      _ -> {:error, :unsafe_url}
    end
  rescue
    _ -> {:error, :unsafe_url}
  end

  def normalize_url(_), do: {:error, :unsafe_url}

  def fetch(url, recipe_name \\ "") do
    task =
      Task.async(fn ->
        try do
          read(url, recipe_name, 0)
        rescue
          _ -> {:error, :unreadable}
        catch
          _, _ -> {:error, :unreadable}
        end
      end)

    case Task.yield(task, 15_000) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _ -> {:error, :timeout}
    end
  end

  defp read(url, name, redirects) do
    with {:ok, canonical} <- normalize_url(url),
         uri = URI.parse(canonical),
         {:ok, addresses} <- resolve(uri.host),
         true <-
           addresses != [] and length(addresses) <= 16 and Enum.all?(addresses, &public_ip?/1),
         address = hd(addresses),
         {:ok, response} <- request(uri, address) do
      cond do
        response.status in @redirects and redirects < 3 ->
          case Req.Response.get_header(response, "location") do
            [location] -> read(URI.merge(uri, location) |> URI.to_string(), name, redirects + 1)
            _ -> {:error, :redirect}
          end

        response.status in @redirects ->
          {:error, :redirect}

        response.status != 200 ->
          {:error, {:http, response.status}}

        response.body == :too_large ->
          {:error, :too_large}

        response.body == :unsupported ->
          {:error, :unsupported}

        true ->
          with {:ok, text} <- extract(response.body, name) do
            {:ok,
             %{
               "url" => canonical,
               "text" => text,
               "sha256" => :crypto.hash(:sha256, text) |> Base.encode16(case: :lower),
               "fetched_at" => DateTime.to_iso8601(DateTime.utc_now())
             }}
          end
      end
    else
      false -> {:error, :unsafe_url}
      {:error, _} = error -> error
    end
  end

  defp resolve(host) do
    resolver = Keyword.get(config(), :resolver, &dns/1)
    resolver.(host)
  end

  defp dns(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} ->
        {:ok, [ip]}

      _ ->
        addresses =
          Enum.flat_map([:inet, :inet6], fn family ->
            case :inet.getaddrs(String.to_charlist(host), family) do
              {:ok, ips} -> ips
              _ -> []
            end
          end)

        if addresses == [], do: {:error, :dns}, else: {:ok, Enum.uniq(addresses)}
    end
  end

  defp request(uri, ip) do
    pinned = %{uri | host: :inet.ntoa(ip) |> to_string(), authority: nil, fragment: nil}
    host = if String.contains?(uri.host, ":"), do: "[#{uri.host}]", else: uri.host

    options = [
      headers: [
        {"host", host},
        {"accept", "text/html, application/xhtml+xml, text/plain"},
        {"accept-encoding", "identity"},
        {"user-agent", "CozyCheckout-RecipeReader/1.0"}
      ],
      auth: nil,
      retry: false,
      redirect: false,
      raw: true,
      receive_timeout: 5_000,
      request_timeout: 8_000,
      connect_options: [hostname: uri.host, timeout: 3_000],
      into: fn {:data, chunk}, {req, resp} ->
        cond do
          resp.status in @redirects ->
            {:halt, {req, resp}}

          not supported?(resp) ->
            {:halt, {req, %{resp | body: :unsupported}}}

          byte_size(resp.body) + byte_size(chunk) > @max_bytes ->
            {:halt, {req, %{resp | body: :too_large}}}

          true ->
            {:cont, {req, %{resp | body: resp.body <> chunk}}}
        end
      end
    ]

    Req.get(
      URI.to_string(pinned),
      Keyword.merge(options, Keyword.get(config(), :req_options, []))
    )
  end

  defp supported?(response) do
    type =
      response
      |> Req.Response.get_header("content-type")
      |> List.first("")
      |> String.downcase()
      |> String.split(";")
      |> hd()
      |> String.trim()

    encoding = Req.Response.get_header(response, "content-encoding")

    type in ["text/html", "application/xhtml+xml", "text/plain"] and
      encoding in [[], ["identity"]]
  end

  def public_ip?(ip) when tuple_size(ip) == 4 do
    Enum.all?(Tuple.to_list(ip), &(&1 in 0..255)) and
      not Enum.any?(@blocked_v4, fn {network, bits} -> cidr?(ip, network, bits, 8) end)
  end

  def public_ip?(ip) when tuple_size(ip) == 8 do
    Enum.all?(Tuple.to_list(ip), &(&1 in 0..65535)) and
      cidr?(ip, {0x2000, 0, 0, 0, 0, 0, 0, 0}, 3, 16) and
      not cidr?(ip, {0x2001, 0, 0, 0, 0, 0, 0, 0}, 23, 16) and
      not cidr?(ip, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 0}, 32, 16) and
      not cidr?(ip, {0x2002, 0, 0, 0, 0, 0, 0, 0}, 16, 16) and
      not cidr?(ip, {0x3FFF, 0, 0, 0, 0, 0, 0, 0}, 20, 16)
  end

  def public_ip?(_), do: false

  defp cidr?(ip, network, bits, width) do
    encode = fn tuple -> Enum.reduce(Tuple.to_list(tuple), 0, &((&2 <<< width) + &1)) end
    shift = tuple_size(ip) * width - bits
    encode.(ip) >>> shift == encode.(network) >>> shift
  end

  defp local_name?(host) do
    host = host |> String.downcase() |> String.trim_trailing(".")

    host in ["localhost", "local", "internal", "metadata.google.internal"] or
      Enum.any?([".localhost", ".local", ".internal", ".home.arpa"], &String.ends_with?(host, &1))
  end

  @doc "Extract recipe JSON-LD when available, otherwise readable article text. Never executes scripts."
  def extract(html, name \\ "")

  def extract(html, name) when is_binary(html) and byte_size(html) <= @max_bytes do
    if String.valid?(html) do
      tree = parse_html(html)

      recipes =
        tree
        |> scripts()
        |> Enum.flat_map(fn json ->
          case Jason.decode(json) do
            {:ok, data} -> recipe_objects(data, 0)
            _ -> []
          end
        end)

      recipe =
        Enum.find(
          recipes,
          &(CozyCheckout.Recipes.normalize(instruction_text(&1["name"])) ==
              CozyCheckout.Recipes.normalize(name))
        ) || if(length(recipes) == 1, do: hd(recipes))

      text = if recipe, do: recipe_text(recipe), else: readable_article(tree)

      text =
        text
        |> String.replace(~r/[ \t\r]+/u, " ")
        |> String.replace(~r/\n\s*\n+/u, "\n")
        |> String.trim()

      cond do
        byte_size(text) > @max_text -> {:error, :text_too_large}
        String.length(text) < 40 -> {:error, :no_recipe}
        true -> {:ok, text}
      end
    else
      {:error, :encoding}
    end
  rescue
    _ -> {:error, :unreadable}
  end

  def extract(_, _), do: {:error, :too_large}

  defp scripts({"script", attrs, children}) do
    if Enum.any?(attrs, fn {key, value} ->
         key == "type" and String.downcase(value) == "application/ld+json"
       end), do: [Enum.join(children)], else: []
  end

  defp scripts({_, _, children}), do: scripts(children)
  defp scripts(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &scripts/1)
  defp scripts(_), do: []
  defp recipe_objects(_, depth) when depth > 30, do: []

  defp recipe_objects(map, depth) when is_map(map) do
    type = List.wrap(map["@type"])

    if Enum.any?(
         type,
         &(&1 in ["Recipe", "https://schema.org/Recipe", "http://schema.org/Recipe"])
       ), do: [map], else: map |> Map.values() |> Enum.flat_map(&recipe_objects(&1, depth + 1))
  end

  defp recipe_objects(list, depth) when is_list(list),
    do: Enum.flat_map(list, &recipe_objects(&1, depth + 1))

  defp recipe_objects(_, _), do: []

  defp recipe_text(recipe) do
    [
      instruction_text(recipe["name"]),
      instruction_text(recipe["description"]),
      "Suroviny zdroje (normy v aplikaci mají přednost):",
      instruction_text(recipe["recipeIngredient"]),
      "Postup:",
      instruction_text(recipe["recipeInstructions"])
    ]
    |> Enum.join("\n")
    |> plain()
  end

  defp instruction_text(value) when is_binary(value), do: value

  defp instruction_text(value) when is_list(value),
    do: Enum.map_join(value, "\n", &instruction_text/1)

  defp instruction_text(value) when is_map(value),
    do:
      instruction_text(
        value["text"] || value["itemListElement"] || value["name"] || value["@value"]
      )

  defp instruction_text(_), do: ""

  defp readable_article(tree) do
    case find_content(tree, "main") || find_content(tree, "article") do
      nil -> text(tree)
      node -> text(node)
    end
  end

  defp find_content({tag, _, _} = node, tag), do: node
  defp find_content({_, _, children}, tag), do: find_content(children, tag)

  defp find_content(nodes, tag) when is_list(nodes),
    do: Enum.find_value(nodes, &find_content(&1, tag))

  defp find_content(_, _), do: nil

  defp text({tag, _, _})
       when tag in ~w(script style nav footer header form noscript iframe svg head), do: ""

  defp text({_, _, children}), do: "\n" <> text(children) <> "\n"
  defp text(nodes) when is_list(nodes), do: Enum.map_join(nodes, " ", &text/1)
  defp text(value) when is_binary(value), do: value
  defp text(_), do: ""
  # Use the runtime HTML parser directly; sanitizer round-trip markers are not source text.
  defp parse_html(html), do: :mochiweb_html.parse("<recipe-source>" <> html <> "</recipe-source>")
  defp plain(value), do: value |> parse_html() |> text()

  def message(:unsafe_url), do: "Použijte veřejný HTTP nebo HTTPS odkaz bez přihlašovacích údajů."
  def message(:too_large), do: "Webová stránka je příliš velká. Vložte samotný postup jako text."

  def message(:text_too_large),
    do: "Text receptu je příliš dlouhý. Vložte samotný postup jako text."

  def message(:no_recipe), do: "Na stránce není čitelný recept. Vložte postup ručně."
  def message(:unsupported), do: "Odkaz nevrátil HTML nebo prostý text. Vložte postup ručně."
  def message(:encoding), do: "Stránka není v podporovaném UTF-8. Vložte postup ručně."

  def message({:http, status}),
    do: "Web vrátil chybu #{status}. Vložte postup nebo použijte jiný odkaz."

  def message(_), do: "Web se nepodařilo načíst. Zkuste jiný odkaz nebo vložte postup ručně."
end
