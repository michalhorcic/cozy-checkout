defmodule CozyCheckout.Recipes.PrintNotesTest do
  use ExUnit.Case, async: true
  alias CozyCheckout.Recipes.Print

  test "omits the shared appendix from all imported vegetarian recipes" do
    source = File.read!(Application.app_dir(:cozy_checkout, "priv/recipes/vegetarian_2026.json"))

    for recipe <- Jason.decode!(source)["recipes"] do
      notes = Print.notes_for_print(recipe["notes"])
      assert notes =~ "Postup:"
      assert notes =~ "Konvektomat:"
      assert notes =~ "Mražení:"
      refute notes =~ "Společné provozní předpoklady"
      refute notes =~ "Všechny dávky jsou pro 4 dospělé porce"
      refute notes =~ "Alergeny ověř podle konkrétních výrobků"
    end
  end

  test "notes without an appendix stay available, including an inline mention" do
    notes = "Postup: Vařit.\nPoznámka: Společné provozní předpoklady: viz příručka."
    assert Print.notes_for_print(notes) == notes
    assert Print.notes_for_print(nil) == nil
    assert Print.notes_for_print("") == nil
  end

  test "an appendix without recipe-specific notes leaves no empty printed paragraph" do
    assert Print.notes_for_print(
             "Společné provozní předpoklady:\n- První pravidlo.\n- Druhé pravidlo."
           ) == nil

    assert Print.notes_for_print(
             "Postup: Vařit.\r\n\r\nSpolečné provozní předpoklady:\r\n- Pravidlo."
           ) == "Postup: Vařit."
  end
end
