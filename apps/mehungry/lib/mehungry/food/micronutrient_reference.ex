defmodule Mehungry.Food.MicronutrientReference do
  @moduledoc """
  The daily reference intake a day's vitamins and minerals are compared with
  on the nutritionist's Plan ("Vitamins & minerals").

  **Source: EFSA Dietary Reference Values** — *Summary of Dietary Reference
  Values, version 4 (September 2017)*, EFSA, the EU food-safety authority
  (https://www.efsa.europa.eu/sites/default/files/assets/DRV_Summary_tables_jan_17.pdf);
  sodium from EFSA Journal 2019;17(9):5778 (2.0 g/day "safe and adequate").
  Each value is the population reference intake (PRI) where EFSA set one, else
  the adequate intake (AI). Chosen for the person by sex, age, pregnancy and
  breastfeeding:

    * calcium 1000 mg at 18–24, 950 mg from 25;
    * iron for women 16 mg; from 50 the post-menopausal 11 mg (age is the
      proxy — the file does not record menopause);
    * zinc at a phytate intake of 600 mg/day (a mixed diet), plus 1.6 mg in
      pregnancy and 2.9 mg when breastfeeding;
    * thiamin 0.1 mg/MJ and niacin 1.6 mg NE/MJ of the person's energy target
      (the NRV amount when there is no target). USDA niacin is preformed niacin
      only, so the niacin share reads low.

  Without a recorded sex the EU labelling **NRV** (Reg. (EU) 1169/2011 Annex
  XIII, `Food.NutrientClaims.nrv/0`) for an average adult is used. Under 18
  there is no reference (adult values do not apply to children): amounts only.

  **The nutritionist's own limits win.** Where the client file sets a daily
  limit for a mineral — the dietary phase's limits (`ProfessionalClient.
  nutrient_limits`: sodium, potassium, phosphorus, e.g. kidney disease or low
  salt) — `with_client_limits/3` puts it in place of the EFSA value: the row
  becomes a limit (over it is flagged), marked as set by the nutritionist. This
  holds for a child too (a limit needs no adult reference).

  **Focus.** The nutrients the nutritionist watches for the client
  (`ProfessionalClient.focus_micronutrients`, `with_focus/2`) — only these are
  reported as low; the others still show their amounts. Until chosen, the
  default for the profile (`default_focus/1`): pregnancy folate, iron,
  calcium, vitamin D, B12; breastfeeding calcium, vitamin D, vitamin A, B12,
  folate; a woman iron, calcium, folate, vitamin D, magnesium; otherwise
  calcium, vitamin D, magnesium, potassium, folate (the nutrients EU adults
  most often fall short of).

  Upper limits (EFSA tolerable upper intake levels) are given only where they
  apply to the total diet: vitamin D 100 µg, vitamin B6 12 mg, calcium
  2500 mg, zinc 25 mg, copper 5 mg, selenium 255 µg. Vitamin A, folic acid and
  magnesium limits are about preformed retinol, synthetic folic acid and
  supplements, which recipe data cannot tell apart, so none is shown.
  """

  alias Mehungry.Food.NutrientClaims

  # {key, canonical label (the stored tree's name), unit, group}, display order.
  @nutrients [
    {:vitamin_a, "Vitamin A", :ug, :vitamin},
    {:vitamin_d, "Vitamin D", :ug, :vitamin},
    {:vitamin_e, "Vitamin E", :mg, :vitamin},
    {:vitamin_k, "Vitamin K", :ug, :vitamin},
    {:vitamin_c, "Vitamin C", :mg, :vitamin},
    {:thiamin, "Vitamin B1 (Thiamin)", :mg, :vitamin},
    {:riboflavin, "Vitamin B2 (Riboflavin)", :mg, :vitamin},
    {:niacin, "Vitamin B3 (Niacin)", :mg, :vitamin},
    {:pantothenic_acid, "Vitamin B5 (Pantothenic Acid)", :mg, :vitamin},
    {:vitamin_b6, "Vitamin B6", :mg, :vitamin},
    {:biotin, "Vitamin B7 (Biotin)", :ug, :vitamin},
    {:folate, "Folate (Vitamin B9)", :ug, :vitamin},
    {:vitamin_b12, "Vitamin B12", :ug, :vitamin},
    {:calcium, "Calcium", :mg, :mineral},
    {:iron, "Iron", :mg, :mineral},
    {:magnesium, "Magnesium", :mg, :mineral},
    {:zinc, "Zinc", :mg, :mineral},
    {:potassium, "Potassium", :mg, :mineral},
    {:phosphorus, "Phosphorus", :mg, :mineral},
    {:selenium, "Selenium", :ug, :mineral},
    {:copper, "Copper", :mg, :mineral},
    {:manganese, "Manganese", :mg, :mineral},
    {:sodium, "Sodium", :mg, :limit}
  ]

  # EFSA values that are the same for every adult (pregnancy / breastfeeding
  # differences are applied in `efsa/1`).
  @efsa_common %{
    vitamin_d: 15,
    vitamin_k: 70,
    pantothenic_acid: 5,
    biotin: 40,
    folate: 330,
    vitamin_b12: 4.0,
    riboflavin: 1.6,
    phosphorus: 550,
    potassium: 3500,
    manganese: 3.0,
    selenium: 70
  }

  @efsa_by_sex %{
    "male" => %{vitamin_a: 750, vitamin_e: 13, vitamin_c: 110, vitamin_b6: 1.7, iron: 11},
    "female" => %{vitamin_a: 650, vitamin_e: 11, vitamin_c: 95, vitamin_b6: 1.6, iron: 16}
  }

  @magnesium %{"male" => 350, "female" => 300}
  @copper %{"male" => 1.6, "female" => 1.3}
  # Zinc PRI at a phytate intake of 600 mg/day.
  @zinc %{"male" => 11.7, "female" => 9.3}

  @pregnancy %{
    vitamin_a: 700,
    vitamin_c: 105,
    riboflavin: 1.9,
    vitamin_b6: 1.8,
    folate: 600,
    vitamin_b12: 4.5,
    iron: 16,
    copper: 1.5
  }

  @breastfeeding %{
    vitamin_a: 1300,
    vitamin_c: 155,
    riboflavin: 2.0,
    pantothenic_acid: 7,
    vitamin_b6: 1.7,
    biotin: 45,
    folate: 500,
    vitamin_b12: 5.0,
    iron: 16,
    potassium: 4000,
    selenium: 85,
    copper: 1.5
  }

  @upper %{vitamin_d: 100, vitamin_b6: 12, calcium: 2500, zinc: 25, copper: 5, selenium: 255}

  @sodium_limit_mg 2000
  @kj_per_kcal 4.184

  @doc "`[{key, canonical label, unit, group}]` in display order."
  def nutrients, do: @nutrients

  @doc "The nutrient list `NutrientLimits.day_totals/2` takes: `[{key, label, unit}]`."
  def tracked, do: Enum.map(@nutrients, fn {key, label, unit, _} -> {key, label, unit} end)

  @doc """
  The reference for a person: `%{source, profile, values}`.

    * `source` — `:efsa`, `:nrv` (no sex on the file) or `:none` (under 18);
    * `profile` — `%{sex, age_band, state}` for the wording: `age_band` is
      `"18-24" | "25-49" | "50+" | nil`, `state` `:pregnant | :breastfeeding | nil`;
    * `values` — `%{key => %{amount, upper, kind, set_by}}` in the nutrient's
      unit: `kind` `:target` (reach it) or `:limit` (stay under it — sodium's
      2 g), `set_by` `:efsa | :nrv | :nutritionist`;
    * `client_limits` — the keys the client file overrides (`with_client_limits/3`),
      `phase` the file's dietary phase;
    * `focus` — the keys reported as low (`with_focus/2`), `focus_chosen?`
      whether the nutritionist chose them (else the profile's default).

  `person` takes `:sex`, `:age`, `:pregnant?`, `:breastfeeding?`, `:kcal`.
  """
  def for_person(person) do
    age = Map.get(person, :age)

    state =
      cond do
        Map.get(person, :pregnant?) == true -> :pregnant
        Map.get(person, :breastfeeding?) == true -> :breastfeeding
        true -> nil
      end

    # Pregnancy and breastfeeding are a woman's, whether or not the sex was entered.
    sex = if state, do: "female", else: Map.get(person, :sex)

    profile = %{sex: sex, age_band: age_band(age), state: state}

    cond do
      is_integer(age) and age < 18 ->
        %{source: :none, profile: profile, values: %{}, client_limits: [], phase: nil}
        |> put_default_focus()

      sex in ["male", "female"] ->
        %{
          source: :efsa,
          profile: profile,
          values: efsa(sex, age, state, Map.get(person, :kcal)),
          client_limits: [],
          phase: nil
        }
        |> put_default_focus()

      true ->
        %{source: :nrv, profile: profile, values: nrv(), client_limits: [], phase: nil}
        |> put_default_focus()
    end
  end

  @doc "The default focus for a reference's profile (see the moduledoc)."
  def default_focus(%{profile: %{state: :pregnant}}),
    do: [:folate, :iron, :calcium, :vitamin_d, :vitamin_b12]

  def default_focus(%{profile: %{state: :breastfeeding}}),
    do: [:calcium, :vitamin_d, :vitamin_a, :vitamin_b12, :folate]

  def default_focus(%{profile: %{sex: "female"}}),
    do: [:iron, :calcium, :folate, :vitamin_d, :magnesium]

  def default_focus(_reference), do: [:calcium, :vitamin_d, :magnesium, :potassium, :folate]

  defp put_default_focus(reference),
    do: Map.merge(reference, %{focus: default_focus(reference), focus_chosen?: false})

  @doc """
  `reference` with the nutritionist's chosen focus (stored keys, strings or
  atoms); `nil` keeps the profile's default.
  """
  def with_focus(reference, nil), do: put_default_focus(reference)

  def with_focus(reference, keys),
    do: %{
      reference
      | focus: keys |> normalize_focus() |> Enum.map(&String.to_existing_atom/1),
        focus_chosen?: true
    }

  @doc """
  Focus keys as stored: known nutrient keys only, no duplicates, as strings;
  `nil` stays `nil` (the default).
  """
  def normalize_focus(nil), do: nil

  def normalize_focus(keys) when is_list(keys) do
    known = MapSet.new(@nutrients, fn {key, _, _, _} -> Atom.to_string(key) end)

    keys
    |> Enum.map(&to_string/1)
    |> Enum.filter(&MapSet.member?(known, &1))
    |> Enum.uniq()
  end

  defp age_band(age) when is_integer(age) and age >= 18 and age <= 24, do: "18-24"
  defp age_band(age) when is_integer(age) and age >= 25 and age <= 49, do: "25-49"
  defp age_band(age) when is_integer(age) and age >= 50, do: "50+"
  defp age_band(_), do: nil

  defp efsa(sex, age, state, kcal) do
    base =
      @efsa_common
      |> Map.merge(@efsa_by_sex[sex])
      |> Map.merge(%{
        magnesium: @magnesium[sex],
        copper: @copper[sex],
        zinc: @zinc[sex],
        calcium: if(is_integer(age) and age <= 24, do: 1000, else: 950),
        thiamin: per_mj(kcal, 0.1, 1.1),
        niacin: per_mj(kcal, 1.6, 16)
      })
      |> then(fn v ->
        if sex == "female" and is_integer(age) and age >= 50 and is_nil(state),
          do: Map.put(v, :iron, 11),
          else: v
      end)

    values =
      case {sex, state} do
        {"female", :pregnant} ->
          base |> Map.merge(@pregnancy) |> Map.put(:zinc, @zinc["female"] + 1.6)

        {"female", :breastfeeding} ->
          base |> Map.merge(@breastfeeding) |> Map.put(:zinc, @zinc["female"] + 2.9)

        _ ->
          base
      end

    values
    |> Map.new(fn {key, amount} -> {key, target(amount, @upper[key], :efsa)} end)
    |> Map.put(:sodium, limit(@sodium_limit_mg, :efsa))
  end

  defp target(amount, upper, set_by),
    do: %{amount: amount, upper: upper, kind: :target, set_by: set_by}

  defp limit(amount, set_by), do: %{amount: amount, upper: nil, kind: :limit, set_by: set_by}

  @doc """
  `reference` with the client file's own daily limits in place of the EFSA /
  NRV values: `limits` is `%{sodium: mg, potassium: mg, phosphorus: mg}` (nil
  or absent = no limit; `Professionals.NutrientLimits.daily/2`), `phase` the
  file's dietary phase, for the wording.
  """
  def with_client_limits(reference, limits, phase \\ nil) do
    set =
      for key <- [:sodium, :potassium, :phosphorus],
          mg = Map.get(limits || %{}, key),
          is_number(mg) and mg > 0,
          do: {key, mg}

    values =
      Enum.reduce(set, reference.values, fn {key, mg}, acc ->
        Map.put(acc, key, limit(mg, :nutritionist))
      end)

    %{reference | values: values, client_limits: Enum.map(set, &elem(&1, 0)), phase: phase}
  end

  # mg per MJ of the energy target; the NRV amount when there is none.
  defp per_mj(kcal, per_mj, _fallback) when is_number(kcal) and kcal > 0,
    do: Float.round(kcal * @kj_per_kcal / 1000 * per_mj, 1)

  defp per_mj(_kcal, _per_mj, fallback), do: fallback

  defp nrv do
    nrv = NutrientClaims.nrv()

    @nutrients
    |> Enum.flat_map(fn {key, label, unit, _group} ->
      case nrv[label] do
        {amount, nrv_unit} -> [{key, target(in_unit(amount, nrv_unit, unit), nil, :nrv)}]
        nil -> []
      end
    end)
    |> Map.new()
    |> Map.put(:sodium, limit(@sodium_limit_mg, :efsa))
  end

  defp in_unit(amount, "µg", :ug), do: amount
  defp in_unit(amount, "mg", :mg), do: amount
  defp in_unit(amount, "mg", :ug), do: amount * 1000
  defp in_unit(amount, "µg", :mg), do: amount / 1000
end
