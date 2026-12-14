defmodule Mix.Tasks.Recipes.ImportProcedures do
  use Mix.Task
  @shortdoc "Copy source procedures to reviewable drafts, preserving edited recipes and notes"
  def run(_) do
    Mix.Task.run("app.start")

    {:ok, pilots} = CozyCheckout.Recipes.PilotProcedures.import()
    Mix.shell().info("Připraveno #{pilots} pilotních návrhů.")

    case CozyCheckout.Recipes.LegacyProcedures.import() do
      {:ok, count} ->
        Mix.shell().info("Převedeno #{count} receptů. Postupy zůstávají návrhy k ověření.")

      {:error, reason} ->
        Mix.raise(inspect(reason))
    end
  end
end
