defmodule Mehungry.Professionals.ClientIntake do
  @moduledoc """
  A baseline dietary-history assessment for a `ProfessionalClient` (the intake
  form filled at the first appointment).

  Anthropometric and energy figures are typed columns (queryable); the rest of
  the questionnaire — medical history, lifestyle, eating behavior, and the
  24-hour recall — lives in the free-form JSONB `details` map under the known
  keys documented below. Modeled `has_many` off the client (keyed by
  `assessed_on`) so a client can be re-assessed over time.

  Known `details` keys: `reason_for_visit`, `weight_fluctuations`,
  `marital_status`, `milestone_events`, `past_attempts`, `family_weight_history`,
  `hereditary_conditions`, `gi_function`, `medications`, `blood_biochem`,
  `thyroid_tests`, `gynecological_history`, `allergies`, `alcohol`, `fluids`,
  `smoking`, `sleep`, `physical_activity`, `food_intolerances`, `food_aversions`,
  `special_eating_habits`, `unconscious_eating`, `emotional_overeating`,
  `overconsumption`, `expectations_assessment`, `reason_justification`,
  `observations`, `notes`, and nested `recall_24h` (`breakfast`, `mid_morning`,
  `lunch`, `afternoon`, `dinner`, `vegetable_intake`, `fruit_intake`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Professionals.Anthropometrics

  schema "client_intakes" do
    field :assessed_on, :date
    field :height_m, :float
    field :weight_kg, :float
    field :bmi, :float
    field :usual_weight_kg, :float
    field :ideal_weight_kg, :float
    field :adjusted_weight_kg, :float
    field :bmr_kcal, :integer
    field :tdee_kcal, :integer
    # Prescribed daily energy target — set only when the nutritionist chooses to
    # differ from the estimated TDEE; nil means "plan to TDEE". Never auto-filled.
    field :target_kcal, :integer
    # The macro split the nutritionist aims a day at, as % of energy (C-8): all
    # three or none, summing to 100. Grams are derived — see `MacroTargets`.
    field :target_protein_pct, :integer
    field :target_carbs_pct, :integer
    field :target_fat_pct, :integer
    field :sex, :string
    field :age, :integer
    field :activity_level, :string
    field :goal, :string
    # Direction of the goal (lose | maintain | gain) — picks the calorie band a plan
    # must land in when no explicit target_kcal is set. nil ⇒ maintain.
    field :goal_type, :string
    field :details, :map, default: %{}
    # Pregnancy (8-G): weeks — or, when weeks aren't known, the trimester — at
    # `assessed_on`, the weight before pregnancy, GDM, and breastfeeding.
    # See `Professionals.Pregnancy`.
    field :pregnancy_weeks, :integer
    field :pregnancy_trimester, :integer
    field :pre_pregnancy_weight_kg, :float
    field :gestational_diabetes, :boolean, default: false
    field :breastfeeding, :boolean, default: false
    # 9-A: the expected date of delivery — dates the pregnancy when weeks
    # aren't known, and ends pregnancy mode two weeks after it.
    field :due_date, :date
    # 9-A: a sign of pregnancy from elsewhere on the file (a linked
    # gestational-diabetes condition), set by `Professionals` when the intake is
    # loaded for a client. Not stored.
    field :pregnancy_signal, :string, virtual: true

    belongs_to :professional_client, Mehungry.Professionals.ProfessionalClient

    timestamps()
  end

  @decimal_fields [
    :height_m,
    :weight_kg,
    :bmi,
    :usual_weight_kg,
    :ideal_weight_kg,
    :adjusted_weight_kg,
    :pre_pregnancy_weight_kg
  ]

  def changeset(intake, attrs) do
    attrs = Mehungry.Professionals.DecimalComma.normalize(attrs, @decimal_fields)

    intake
    |> cast(attrs, [
      :professional_client_id,
      :assessed_on,
      :height_m,
      :weight_kg,
      :bmi,
      :usual_weight_kg,
      :ideal_weight_kg,
      :adjusted_weight_kg,
      :bmr_kcal,
      :tdee_kcal,
      :target_kcal,
      :target_protein_pct,
      :target_carbs_pct,
      :target_fat_pct,
      :sex,
      :age,
      :activity_level,
      :goal,
      :goal_type,
      :details,
      :pregnancy_weeks,
      :pregnancy_trimester,
      :pre_pregnancy_weight_kg,
      :gestational_diabetes,
      :breastfeeding,
      :due_date
    ])
    |> validate_required([:professional_client_id])
    |> validate_inclusion(:sex, Anthropometrics.sex_values())
    |> validate_inclusion(:activity_level, Anthropometrics.activity_values())
    |> validate_inclusion(:goal_type, Mehungry.Professionals.CalorieBand.goal_type_values())
    |> validate_number(:age, greater_than: 0, less_than: 130)
    |> validate_number(:target_kcal, greater_than: 0, less_than: 20_000)
    |> validate_macro_targets()
    |> validate_number(:pregnancy_weeks, greater_than: 0, less_than_or_equal_to: 42)
    |> validate_inclusion(:pregnancy_trimester, [1, 2, 3])
    |> normalize_height()
    |> validate_number(:height_m,
      greater_than_or_equal_to: Anthropometrics.min_height_m(),
      less_than_or_equal_to: Anthropometrics.max_height_m(),
      message: "enter the height in cm (e.g. 165)"
    )
    |> validate_weights()
    |> validate_number(:bmr_kcal, greater_than: 0, less_than: 6_000)
    |> validate_number(:tdee_kcal, greater_than: 0, less_than: 8_000)
    |> maybe_fill_energy()
    |> foreign_key_constraint(:professional_client_id)
  end

  @macro_fields [:target_protein_pct, :target_carbs_pct, :target_fat_pct]

  # The macro split is all three or none; each 1–98 and the three add up to 100.
  defp validate_macro_targets(changeset) do
    values = Enum.map(@macro_fields, &{&1, get_field(changeset, &1)})

    cond do
      Enum.all?(values, fn {_f, v} -> is_nil(v) end) ->
        changeset

      Enum.any?(values, fn {_f, v} -> is_nil(v) end) ->
        Enum.reduce(values, changeset, fn
          {field, nil}, acc -> add_error(acc, field, "is required with the other two")
          _set, acc -> acc
        end)

      true ->
        changeset =
          Enum.reduce(@macro_fields, changeset, fn field, acc ->
            validate_number(acc, field, greater_than_or_equal_to: 1, less_than_or_equal_to: 98)
          end)

        if Enum.sum(Enum.map(values, &elem(&1, 1))) == 100,
          do: changeset,
          else: add_error(changeset, :target_fat_pct, "the three percentages must add up to 100")
    end
  end

  # Greek forms record height in cm, and the field takes either: 165 → 1.65 m.
  # Anything above 3 can only be centimetres (5-A — 165 typed into a metres field
  # once gave BMI 0 and a 100,000 kcal plan range).
  defp normalize_height(changeset) do
    case get_change(changeset, :height_m) do
      h when is_number(h) and h > 3 -> put_change(changeset, :height_m, Float.round(h / 100, 3))
      _ -> changeset
    end
  end

  defp validate_weights(changeset) do
    Enum.reduce(
      ~w(weight_kg usual_weight_kg ideal_weight_kg adjusted_weight_kg pre_pregnancy_weight_kg)a,
      changeset,
      fn f, acc ->
        validate_number(acc, f,
          greater_than_or_equal_to: Anthropometrics.min_weight_kg(),
          less_than_or_equal_to: Anthropometrics.max_weight_kg(),
          message: Anthropometrics.weight_range_message()
        )
      end
    )
  end

  # Fill BMI / BMR / TDEE from the raw inputs, but ONLY where the field is blank —
  # never overwrite a value the nutritionist typed (the live editor handles the
  # "recompute as inputs change" case). Uniform safety-net for CSV import, the API,
  # and first save.
  defp maybe_fill_energy(changeset) do
    derived =
      Anthropometrics.compute(%{
        height_m: get_field(changeset, :height_m),
        weight_kg: get_field(changeset, :weight_kg),
        sex: get_field(changeset, :sex),
        age: get_field(changeset, :age),
        activity_level: get_field(changeset, :activity_level)
      })

    changeset =
      Enum.reduce([:bmi, :bmr_kcal, :tdee_kcal], changeset, fn field, acc ->
        case {get_field(acc, field), Map.get(derived, field)} do
          {nil, value} when not is_nil(value) -> put_change(acc, field, value)
          _ -> acc
        end
      end)

    child_energy(changeset, derived)
  end

  # Under 18 (8-F) there is no adult BMR; energy is the IOM EER unless the
  # nutritionist typed one in this save. An adult figure stored before is
  # replaced.
  defp child_energy(changeset, derived) do
    if Mehungry.Professionals.Paediatrics.paediatric?(get_field(changeset, :age)) do
      changeset = put_change(changeset, :bmr_kcal, nil)

      if Map.has_key?(changeset.changes, :tdee_kcal) and
           get_change(changeset, :tdee_kcal) != Map.get(derived, :tdee_kcal),
         do: changeset,
         else: put_change(changeset, :tdee_kcal, Map.get(derived, :tdee_kcal))
    else
      changeset
    end
  end
end
