defmodule Mehungry.Professionals.PlanAdherence do
  @moduledoc """
  Planned meals marked eaten, per week, on the client's file (outside review
  D-3).

  Counts the meals the nutritionist put on the client's calendar (with a
  recipe), on past days only, and how many of them the client ticked "I ate
  this" in the phone app (`History.toggle_recipe_consumed/2`). Meals the client
  added and meals another nutritionist planned are never counted; day notes are
  never read.

  Read only for the nutritionist the client is assigned to, and only with the
  client's health-data consent (`Professionals.clinical_consent_granted?/1`) —
  the same rule as the client calendar (`Professionals.ClientCalendarAccess`).
  Without consent only whether this nutritionist planned anything in those
  weeks is said (their own plan, not the client's data), so the file can ask
  for consent.
  """

  alias Mehungry.{History, Professionals}

  @doc """
  The last `weeks` weeks up to yesterday (`today` in the workspace's zone),
  newest first, every week listed (zero when nothing was planned):

      {:ok, %{weeks: [%{monday, planned, eaten, current?}], any_planned?, any_eaten?}}

  `{:consent_required, %{any_planned?: boolean}}` when the client has not
  given health-data consent, or `:not_assigned` when the client is not (or no
  longer) the nutritionist's.
  """
  def weekly(professional_id, client_id, %Date{} = today, weeks \\ 8)
      when is_integer(weeks) and weeks > 0 do
    case Professionals.get_assignment(professional_id, client_id) do
      nil ->
        :not_assigned

      _assignment ->
        this_monday = Date.beginning_of_week(today)
        from = Date.add(this_monday, -7 * (weeks - 1))
        to = Date.add(today, -1)

        counts =
          if Date.compare(to, from) == :lt,
            do: %{},
            else: History.planned_meals_marked_eaten(client_id, professional_id, from, to)

        if Professionals.clinical_consent_granted?(client_id),
          do: {:ok, summary(counts, this_monday, weeks)},
          else:
            {:consent_required,
             %{any_planned?: Enum.any?(counts, fn {_monday, {planned, _}} -> planned > 0 end)}}
    end
  end

  defp summary(counts, this_monday, weeks) do
    rows =
      for i <- 0..(weeks - 1) do
        monday = Date.add(this_monday, -7 * i)
        {planned, eaten} = Map.get(counts, monday, {0, 0})
        %{monday: monday, planned: planned, eaten: eaten, current?: i == 0}
      end

    %{
      weeks: rows,
      any_planned?: Enum.any?(rows, &(&1.planned > 0)),
      any_eaten?: Enum.any?(rows, &(&1.eaten > 0))
    }
  end
end
