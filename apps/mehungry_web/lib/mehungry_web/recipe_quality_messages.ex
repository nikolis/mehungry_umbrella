defmodule MehungryWeb.RecipeQualityMessages do
  @moduledoc """
  What the author is told when a recipe does not pass the recipe filter
  (`Mehungry.Food.RecipeQuality`): the reason codes stored on the recipe turned
  into sentences, in the current Gettext locale. Shared by the save flash, the
  banner on the recipe page and the `/api/v1` recipe payload, so all three say
  the same thing.
  """

  use Gettext, backend: MehungryWeb.Gettext

  @doc "One sentence per reason code. An unknown code is dropped."
  def reasons(codes) when is_list(codes),
    do: codes |> Enum.map(&reason/1) |> Enum.reject(&is_nil/1)

  def reasons(_), do: []

  defp reason("too_few_ingredients"), do: gettext("it needs at least two ingredients")

  defp reason("too_little_food"),
    do: gettext("the ingredient amounts are too small to make a serving")

  defp reason("no_real_steps"), do: gettext("the steps don't explain how to make it")
  defp reason("ai_not_a_recipe"), do: gettext("it doesn't read like a real recipe")
  defp reason(_), do: nil

  @doc """
  The full message for a recipe the filter is holding private, or nil when the
  recipe is not held (`quality_status` other than `"failed"` / `"rechecking"`).
  """
  def message(%{quality_status: "failed", quality_reasons: codes}) do
    case reasons(codes) do
      [] ->
        gettext(
          "This recipe didn't pass our recipe check, so only you can see it. Edit it and save again to have it checked."
        )

      sentences ->
        gettext(
          "This recipe didn't pass our recipe check, so only you can see it: %{reasons}. Edit it and save again to have it checked.",
          reasons: Enum.join(sentences, "; ")
        )
    end
  end

  def message(%{quality_status: "rechecking"}) do
    gettext(
      "We're checking this recipe again. Only you can see it until it passes — that usually takes a few seconds."
    )
  end

  def message(_), do: nil

  @doc "`message/1` rendered in `locale` (the REST API has no ambient locale)."
  def message(recipe, locale) when is_binary(locale) do
    Gettext.with_locale(MehungryWeb.Gettext, locale, fn -> message(recipe) end)
  end

  def message(recipe, _locale), do: message(recipe)

  @doc "The flash shown right after a save that left the recipe held, or nil."
  def save_flash(%{quality_status: "failed"} = recipe) do
    gettext("Saved as private.") <> " " <> message(recipe)
  end

  def save_flash(%{quality_status: "rechecking"} = recipe) do
    gettext("Saved.") <> " " <> message(recipe)
  end

  def save_flash(_), do: nil
end
