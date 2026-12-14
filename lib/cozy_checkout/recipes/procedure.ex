defmodule CozyCheckout.Recipes.Procedure do
  @moduledoc "Versioned procedure contract shared by the editor, AI and immutable cooking snapshots."
  @phases ~w(day_before prepare cook serve)
  @origins ~w(source ai manual)

  def empty,
    do: %{
      "version" => 1,
      "steps" => [],
      "questions" => [],
      "verified_for" => "",
      "exceptions" => [],
      "ingredient_proposals" => [],
      "batch_servings" => nil
    }

  def step do
    %{
      "id" => Ecto.UUID.generate(),
      "title" => "",
      "instruction" => "",
      "phase" => "cook",
      "active" => nil,
      "wait" => nil,
      "maximum" => nil,
      "timer" => nil,
      "result" => "",
      "equipment" => [],
      "uses" => [],
      "after" => [],
      "origin" => "manual"
    }
  end

  def validate(doc, line_ids) do
    with true <-
           is_map(doc) and
             MapSet.new(Map.keys(doc)) ==
               MapSet.new(
                 ~w(version steps questions verified_for exceptions ingredient_proposals batch_servings)
               ),
         1 <- doc["version"],
         steps when is_list(steps) and length(steps) in 1..100 <- doc["steps"],
         true <- Enum.all?(steps, &valid_step?(&1, line_ids)),
         ids = Enum.map(steps, & &1["id"]),
         true <- length(ids) == length(Enum.uniq(ids)),
         true <-
           Enum.all?(steps, fn s ->
             Enum.all?(s["after"], &(&1["id"] in ids and &1["id"] != s["id"]))
           end),
         true <- acyclic?(steps),
         true <- shares_valid?(steps),
         true <- strings?(doc["questions"], 30, 500),
         true <- strings?(doc["ingredient_proposals"], 30, 500),
         true <-
           is_nil(doc["batch_servings"]) or
             (is_integer(doc["batch_servings"]) and doc["batch_servings"] in 1..10000),
         true <- text?(doc["verified_for"], 500),
         true <- is_list(doc["exceptions"]) and length(doc["exceptions"]) <= 100,
         true <-
           Enum.all?(doc["exceptions"], fn e ->
             is_map(e) and Enum.sort(Map.keys(e)) == ~w(line_id reason) and
               e["line_id"] in line_ids and text?(e["reason"], 500) and
               String.trim(e["reason"]) != ""
           end) do
      {:ok, doc}
    else
      _ -> {:error, "Zkontrolujte kroky, vazby surovin, časy a závislosti."}
    end
  end

  defp valid_step?(s, ids) when is_map(s) do
    MapSet.delete(MapSet.new(Map.keys(s)), "parameters") == MapSet.new(Map.keys(step())) and
      valid_parameters?(s["parameters"]) and
      is_binary(s["id"]) and byte_size(s["id"]) in 1..80 and
      text?(s["title"], 160) and String.trim(s["title"]) != "" and
      text?(s["instruction"], 4000) and String.trim(s["instruction"]) != "" and
      s["phase"] in @phases and s["origin"] in @origins and text?(s["result"], 1000) and
      Enum.all?(~w(active wait maximum timer), &duration?(s[&1])) and
      (is_nil(s["maximum"]) or s["maximum"] >= (s["wait"] || 0)) and
      strings?(s["equipment"], 10, 100) and is_list(s["uses"]) and length(s["uses"]) <= 100 and
      Enum.all?(s["uses"], fn u ->
        is_map(u) and MapSet.new(Map.keys(u)) == MapSet.new(~w(line_id share preparation)) and
          u["line_id"] in ids and decimal_share?(u["share"]) and text?(u["preparation"], 300)
      end) and
      length(Enum.uniq_by(s["uses"], & &1["line_id"])) == length(s["uses"]) and
      is_list(s["after"]) and length(s["after"]) <= 100 and
      Enum.all?(s["after"], fn d ->
        is_map(d) and MapSet.new(Map.keys(d)) == MapSet.new(~w(id event delay)) and
          is_binary(d["id"]) and d["event"] in ~w(done started) and is_integer(d["delay"]) and
          d["delay"] in 0..172_800
      end)
  end

  defp valid_step?(_, _), do: false

  defp valid_parameters?(nil), do: true

  defp valid_parameters?(params) when is_map(params) do
    Enum.all?(params, fn {key, value} ->
      key in ~w(temperature core_temperature mode humidity tip) and
        text?(value, if(key == "tip", do: 1000, else: 100))
    end)
  end

  defp valid_parameters?(_), do: false

  defp text?(s, max),
    do: is_binary(s) and String.length(s) <= max and not String.contains?(s, ["<", ">"])

  defp strings?(s, max, size),
    do: is_list(s) and length(s) <= max and Enum.all?(s, &text?(&1, size))

  defp duration?(nil), do: true
  defp duration?(n), do: is_integer(n) and n in 0..172_800

  defp decimal_share?(s) when is_binary(s) do
    byte_size(s) <= 14 and Regex.match?(~r/^(0(?:\.[0-9]{1,12})?|1(?:\.0{1,12})?)$/, s)
  end

  defp decimal_share?(_), do: false

  defp shares_valid?(steps) do
    steps
    |> Enum.flat_map(& &1["uses"])
    |> Enum.group_by(& &1["line_id"])
    |> Enum.all?(fn {_, uses} ->
      Enum.reduce(uses, Decimal.new(0), &Decimal.add(&2, Decimal.new(&1["share"])))
      |> Decimal.compare(1) != :gt
    end)
  end

  defp acyclic?(steps), do: consume(steps, MapSet.new())
  defp consume([], _), do: true

  defp consume(steps, seen) do
    {ready, rest} =
      Enum.split_with(steps, fn s -> Enum.all?(s["after"], &MapSet.member?(seen, &1["id"])) end)

    ready != [] and consume(rest, Enum.reduce(ready, seen, &MapSet.put(&2, &1["id"])))
  end

  def issues(doc, lines) do
    totals = doc["steps"] |> Enum.flat_map(& &1["uses"]) |> Enum.group_by(& &1["line_id"])
    explained = Enum.map(doc["exceptions"] || [], & &1["line_id"])

    Enum.flat_map(lines, fn line ->
      uses = Map.get(totals, line.id, [])

      if Enum.all?(uses, &decimal_share?(&1["share"])) do
        total = Enum.reduce(uses, Decimal.new(0), &Decimal.add(&2, Decimal.new(&1["share"])))

        if Decimal.compare(total, 1) != :eq and line.id not in explained,
          do: ["#{line.ingredient.name}: nerozdělené množství"],
          else: []
      else
        ["#{line.ingredient.name}: neplatný podíl"]
      end
    end)
  end
end
