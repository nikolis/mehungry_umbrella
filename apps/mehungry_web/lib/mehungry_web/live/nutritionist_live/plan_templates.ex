defmodule MehungryWeb.NutritionistLive.PlanTemplates do
  @moduledoc """
  Applying a template to a client's plan (worklist 5-J): the nutritionist's
  templates (blueprint plans, the starter diet patterns included) and putting
  one on the client's calendar from a start date. Shared by the Plan page and
  the client file.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.MealBlueprints

  @doc "Select options for every finished template: `{\"Template — Plan\", plan_id}`."
  def options(professional_id) do
    for bp <- MealBlueprints.list_blueprints_for_user(professional_id),
        plan <- MealBlueprints.list_plans_for_blueprint(professional_id, bp.id),
        plan.status == "completed" do
      # A week saved as a template (6-C) has one name for both.
      {if(bp.name == plan.name, do: bp.name, else: "#{bp.name} — #{plan.name}"), plan.id}
    end
  end

  @doc """
  Puts template plan `plan_id` (one of `professional_id`'s) on `client`'s
  calendar from `start_date` (ISO). `scope_opts` (`[planned_by: id]` for a
  client without health-data consent) limits what it replaces
  (`MealBlueprints.import_plan_to_calendar/4`). `{:ok, message}` or
  `{:error, message}`.
  """
  def apply(professional_id, client, plan_id, start_date, scope_opts \\ []) do
    with {plan_id, ""} <- Integer.parse(to_string(plan_id || "")),
         {:ok, start} <- Date.from_iso8601(start_date || ""),
         :ok <- not_in_past(start),
         %_{} = plan <- get_plan(professional_id, plan_id) do
      {:ok, created, skipped, deleted} =
        MealBlueprints.import_plan_to_calendar(
          client.id,
          plan,
          start,
          [added_by: professional_id] ++ scope_opts
        )

      {:ok, message(created, skipped, deleted, client)}
    else
      {:error, :past} -> {:error, gettext("The start date can't be in the past.")}
      _ -> {:error, gettext("Pick a plan and a valid start date.")}
    end
  end

  # Owner-scoped: `get_plan!/2` raises if the plan isn't this professional's.
  defp get_plan(professional_id, plan_id) do
    MealBlueprints.get_plan!(professional_id, plan_id)
  rescue
    Ecto.NoResultsError -> nil
  end

  defp not_in_past(date),
    do: if(Date.compare(date, Date.utc_today()) == :lt, do: {:error, :past}, else: :ok)

  @doc "\"Added 12 meals to Maria's calendar, replacing 3 existing meals that week.\""
  def message(created, skipped, deleted, client) do
    whose = MehungryWeb.ClientNames.name(client)

    [
      gettext("Added %{created} meals to %{whose}'s calendar", created: created, whose: whose),
      deleted > 0 &&
        ngettext(
          ", replacing %{count} existing meal that week",
          ", replacing %{count} existing meals that week",
          deleted,
          count: deleted
        ),
      skipped > 0 && gettext(" (%{skipped} skipped)", skipped: skipped),
      "."
    ]
    |> Enum.reject(&(&1 == false))
    |> Enum.join()
  end
end
