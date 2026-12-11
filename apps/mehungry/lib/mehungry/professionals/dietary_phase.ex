defmodule Mehungry.Professionals.DietaryPhase do
  @moduledoc """
  Clinical dietary phases a nutritionist can put a client in (worklist P2-05),
  and what an AI meal-plan draft must leave out while the client is in one.

  The phase lives on the client file (`ProfessionalClient.dietary_phase`). The
  draft enforces it through the planner's existing guards, so nothing the phase
  excludes is ever offered to the model:

    * `ingredient_ids/1` — ingredients whose name names an excluded food (matched
      at word boundaries); any recipe containing one is dropped, and they are
      never offered as a snack;
    * `title_terms/1` — words that drop a recipe by its title, matched at word
      starts (e.g. "salad" in a low-residue phase, where raw vegetables are out);
    * `guidance/1` — a short brief for the prompt: what the phase is for and what
      to prefer.

  The lists are a conservative first cut for the common Greek-clinic cases, in
  English (USDA ingredient names) and Greek (recipe titles). They are not a
  substitute for the nutritionist's judgement: the draft is always reviewed.
  """

  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Food.Ingredient

  # `renal_ckd` (8-G): CKD stages 3–4, not on dialysis. Nothing is excluded by
  # name; the plan is held to the client's nutrient limits
  # (`Professionals.NutrientLimits`) and the guidance below.
  # `gestational_diabetes` (8-G): carbohydrate spread over 3 meals and 2–3
  # snacks, at least 175 g a day (the `carbs_g_min` limit), no weight loss.
  # `low_salt` (8-G): sodium under the client's limit (WHO: 2,000 mg a day
  # pre-filled), the obviously salty products left out by name.
  @phases ~w(low_residue low_fodmap renal_ckd gestational_diabetes low_salt)

  # Regex alternatives matched against ingredient names at word boundaries.
  @ingredient_words %{
    "low_salt" => [
      "bouillon",
      "stock cubes?",
      "soy sauce",
      "fish sauce",
      "anchov(y|ies)",
      "capers?",
      "pickles?",
      "pickled",
      "salami",
      "bacon",
      "prosciutto",
      "pastrami",
      "corned",
      "salted",
      "cured"
    ],
    "low_residue" => [
      "almonds?",
      "walnuts?",
      "hazelnuts?",
      "pistachios?",
      "cashews?",
      "peanuts?",
      "pecans?",
      "macadamias?",
      "nuts?",
      "chia",
      "flax",
      "flaxseeds?",
      "sesame",
      "tahini",
      "sunflower seeds?",
      "pumpkin seeds?",
      "beans?",
      "lentils?",
      "chickpeas?",
      "peas",
      "fava",
      "bran",
      "wholemeal",
      "whole[- ]wheat",
      "whole[- ]grain",
      "quinoa",
      "bulgur",
      "barley",
      "popcorn",
      "sweet corn",
      "corn, sweet",
      "raisins?",
      "prunes?",
      "dates",
      "figs",
      "raspberr(y|ies)",
      "blackberr(y|ies)"
    ],
    "low_fodmap" => [
      "onions?",
      "garlic",
      "leeks?",
      "shallots?",
      "scallions?",
      "beans?",
      "lentils?",
      "chickpeas?",
      "fava",
      "apples?",
      "pears?",
      "mangos?",
      "mangoes",
      "watermelon",
      "cherr(y|ies)",
      "apricots?",
      "plums?",
      "peaches?",
      "nectarines?",
      "honey",
      "agave",
      "cauliflower",
      "mushrooms?",
      "asparagus",
      "artichokes?",
      "milk",
      "yogh?urt",
      "cream",
      "ricotta",
      "inulin",
      "chicory",
      "cashews?",
      "pistachios?",
      # Gaps found 2026-12-09 against the usual high-FODMAP lists.
      "peas",
      "snow peas?",
      "sugar snaps?",
      "soy ?beans?",
      "soy ?milk",
      "hummus",
      "houmous",
      "falafel",
      "figs?",
      "dates",
      "raisins?",
      "prunes?",
      "sultanas?",
      "currants?",
      "blackberr(y|ies)",
      "boysenberr(y|ies)",
      "persimmons?",
      "lychees?",
      "litchis?",
      "apple ?sauce",
      "savoy",
      "buttermilk",
      "custard",
      "mascarpone",
      "cottage",
      "condensed",
      "sorbitol",
      "mannitol",
      "xylitol",
      "maltitol",
      "isomalt",
      "high[- ]fructose"
    ]
  }

  # Names a phase keeps although a word above matches: lactose-free milk and
  # yogurt are what a low-FODMAP diet uses instead.
  @kept %{"low_fodmap" => "lactose[- ](free|reduced)"}

  @title_terms %{
    "low_residue" =>
      ~w(salad raw σαλάτα ωμό ωμά ωμή φασόλ φακές ρεβύθ ξηροί καρύδ αμύγδαλ σουσάμ ταχίν πλιγούρ ολικής),
    "low_fodmap" =>
      ~w(φασόλ φακές φακη ρεβύθ ρεβίθ σκόρδ κρεμμύδ μανιτάρ κουνουπίδ σπαράγγ αγκινάρ μήλ μηλόπιτ
         αχλάδ χούμους φαλάφελ φάβα αρακά γίγαντ μέλι
         lentil bean chickpea hummus houmous falafel garlic onion mushroom cauliflower asparagus
         artichoke apple pear mango honey watermelon)
  }

  # Title words a phase drops *unless* the title also matches `unless` (2026-12-09,
  # owner decision): in low-FODMAP, big wheat dishes are out — a pizza base, a plate
  # of pasta or a whole pita is a high-FODMAP serving — but their gluten-free
  # versions stay. Kept apart from `@title_terms` so "gluten-free" can't save a dish
  # another term drops (a gluten-free garlic pizza is still out).
  @title_rules %{
    "low_fodmap" => [
      %{
        terms:
          ~w(pizza pita pitta pasta spaghetti penne fettuccine tagliatelle linguine lasagn macaroni
             ravioli tortellini pastitsio couscous bulgur orzo focaccia calzone baguette
             πίτσα πίτα πιτα πίτες μακαρόν παστίτσ λαζάνι σπαγγέτ κουσκούς πλιγούρ χυλοπίτ
             κριθαράκ τραχαν γιουβέτσ φοκάτσ),
        unless: "gluten[- ]?free|χωρίς γλουτένη|χωρις γλουτενη"
      }
    ]
  }

  @doc "Every phase a nutritionist can choose, in display order."
  def all, do: @phases

  @doc "Whether `phase` is a known phase."
  def valid?(phase), do: phase in @phases

  @doc """
  Ids of ingredients a draft in `phase` must avoid, by name. `[]` for no phase.
  Queried per draft (cheap: one regex scan of the ingredient names).
  """
  def ingredient_ids(phase) when phase in @phases do
    case Map.get(@ingredient_words, phase, []) do
      [] -> []
      _words -> phase_ingredient_ids(phase)
    end
  end

  def ingredient_ids(_phase), do: []

  defp phase_ingredient_ids(phase) do
    pattern = "\\m(" <> Enum.join(@ingredient_words[phase], "|") <> ")\\M"
    # A pattern nothing matches when the phase keeps no exceptions.
    kept = Map.get(@kept, phase, "^$x")

    from(i in Ingredient,
      where: fragment("? ~* ?", i.name, ^pattern) and not fragment("? ~* ?", i.name, ^kept),
      select: i.id
    )
    |> Repo.all()
  end

  @doc """
  Whether `phase` excludes the food a name or term describes ("lentils",
  "Almonds, raw") — the same word list `ingredient_ids/1` matches in the
  database. Used to warn when a client's favourite food is off for the phase.
  """
  def excludes?(phase, text) when phase in @phases and is_binary(text) do
    Map.get(@ingredient_words, phase, []) != [] and
      Regex.match?(~r/\b(#{Enum.join(@ingredient_words[phase], "|")})\b/iu, text) and
      not (Map.has_key?(@kept, phase) and Regex.match?(~r/#{@kept[phase]}/iu, text))
  end

  def excludes?(_phase, _text), do: false

  @doc """
  `[%{terms, unless}]` — title words that drop a recipe in `phase` unless the
  title matches the `unless` pattern (e.g. low-FODMAP wheat dishes, kept when
  gluten-free). `[]` for no phase.
  """
  def title_rules(phase) when phase in @phases, do: Map.get(@title_rules, phase, [])
  def title_rules(_phase), do: []

  @doc "Whether `title_rules/1` drop a recipe titled `title` in `phase`."
  def title_dropped?(phase, title) when is_binary(title),
    do: Enum.any?(title_rules(phase), &rule_drops?(&1, title))

  def title_dropped?(_phase, _title), do: false

  @doc false
  def rule_drops?(%{terms: terms, unless: unless}, title) do
    low = String.downcase(title)

    Enum.any?(terms, &Regex.match?(~r/(?<![\p{L}])#{Regex.escape(&1)}/u, low)) and
      not Regex.match?(~r/#{unless}/iu, title)
  end

  @doc "Words (substrings) that drop a recipe by its title in `phase`."
  def title_terms(phase) when phase in @phases, do: Map.get(@title_terms, phase, [])
  def title_terms(_phase), do: []

  @doc "What the excluded foods are, in plain words, for the prompt and the client record."
  def excluded_foods("low_residue"),
    do:
      "raw vegetables and salads, nuts, seeds, legumes (beans, lentils, chickpeas, peas), " <>
        "whole grains and bran, corn, dried fruit, berries with seeds"

  def excluded_foods("low_fodmap"),
    do:
      "onion, garlic, leek, legumes (beans, lentils, chickpeas, peas, soy beans, hummus), " <>
        "high-FODMAP fruit (apple, pear, mango, watermelon, stone fruit, figs, dates, dried " <>
        "fruit, blackberries), honey and polyol sweeteners, cauliflower, mushrooms, " <>
        "asparagus, savoy cabbage, milk and soft dairy (lactose-free is fine), cashews, pistachios, " <>
        "and big wheat dishes (pizza, pasta, pita, couscous, bulgur — gluten-free versions are fine)"

  def excluded_foods("low_salt"),
    do: "stock cubes, soy and fish sauce, anchovies, capers, pickles, and cured or salted meats"

  def excluded_foods(_), do: nil

  @doc "The prompt block for `phase`, or `\"\"` for none."
  def guidance("low_residue") do
    """

    DIETARY PHASE: LOW-RESIDUE (set by the nutritionist — this overrides general
    healthy-eating habits for now). Leave out #{excluded_foods("low_residue")}.
    Prefer well-cooked, peeled, tender vegetables, white rice/pasta/bread, eggs,
    tender lean meat and fish, soups and purées, and ripe peeled fruit (banana,
    melon, cooked apple). The search tools already exclude the foods to leave out.
    """
  end

  def guidance("low_fodmap") do
    """

    DIETARY PHASE: LOW-FODMAP (elimination phase, set by the nutritionist). Leave
    out #{excluded_foods("low_fodmap")}, and keep other wheat, rye and barley to
    small amounts (one slice of bread, not a sandwich). Prefer rice, potatoes, oats, eggs, meat,
    fish, hard cheese, lactose-free yogurt, carrots, courgette, spinach, tomato,
    and low-FODMAP fruit (orange, kiwi, strawberries, grapes, firm banana). Season
    with herbs and garlic-infused oil instead of onion/garlic. The search tools
    already exclude the foods to leave out.
    """
  end

  def guidance("renal_ckd") do
    """

    DIETARY PHASE: CHRONIC KIDNEY DISEASE, STAGES 3–4, NOT ON DIALYSIS (set by the
    nutritionist). Keep each day within the client's nutrient limits given in the
    client context (`nutrient_limits`: protein per day, and sodium, potassium and
    phosphorus where set) — the search results show each recipe's protein,
    sodium, potassium and phosphorus per serving. Protein: modest portions,
    much of it from plant foods. Sodium: no added salt, avoid cured meats, salty
    cheeses (feta, halloumi), olives, pickles, stock cubes and ready-made sauces.
    Prefer fresh over processed foods (phosphate additives). When potassium is
    limited, prefer low-potassium fruit and vegetables (apple, pear, berries,
    grapes, cabbage, peppers, courgette) and keep potatoes, bananas, oranges,
    tomatoes and dried fruit small. Energy should still meet the day's target.
    """
  end

  def guidance("gestational_diabetes") do
    """

    DIETARY PHASE: GESTATIONAL DIABETES (set by the nutritionist). At least
    175 g of carbohydrate every day (ADA), spread evenly over 3 main meals and
    3 snacks — the third is the "Before Bed" slot, a small snack with some
    carbohydrate and protein (e.g. yogurt with a few nuts, a slice of wholegrain
    bread with cheese) every day — never a low-carb day, never skip breakfast or a snack — the
    search results show each recipe's carbohydrate per serving. Prefer
    low-glycaemic, high-fibre carbohydrate (wholegrain bread, legumes, oats,
    vegetables, whole fruit rather than juice), pair carbohydrate with protein,
    keep breakfast's carbohydrate moderate, and avoid sweets, sugary drinks and
    honey. No weight-loss target. Pregnancy food safety: no raw or undercooked
    meat, fish or eggs, no unpasteurised cheese, no liver, no high-mercury fish
    (swordfish, shark), no alcohol.
    """
  end

  def guidance("low_salt") do
    """

    DIETARY PHASE: LOW SALT (set by the nutritionist). Keep each day's sodium
    under the client's limit in `nutrient_limits` — the search results show each
    recipe's sodium per serving. No added salt; season with herbs, lemon,
    garlic, spices and olive oil. Keep feta, halloumi, olives, cured meats,
    ready-made sauces and bread portions small. The search tools already leave
    out stock cubes, soy sauce, anchovies, capers, pickles and cured meats.
    """
  end

  def guidance(_), do: ""
end
