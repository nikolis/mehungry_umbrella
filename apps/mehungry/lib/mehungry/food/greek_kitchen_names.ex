defmodule Mehungry.Food.GreekKitchenNames do
  @moduledoc """
  Everyday Greek food words → the catalogue foods they mean (worklist 7-C).

  The catalogue is USDA (English); its Greek names are translations, often
  literal ("φύλλα αμάρανθου" for what a Greek kitchen calls "βλίτα") and not yet
  there for every food (kefir, gruyère). A nutritionist types the kitchen word,
  so the ingredient search looks it up here first: each entry names the foods
  it means, most likely first, with the Greek label shown when the food has no
  verified Greek name of its own.

  Keys are matched against the words of the search, lower-case, without accents
  and with ς as σ: a key ending in `*` matches a word starting with it
  ("γραβιερ*" ← "γραβιέρα"), any other key the whole word only ("μελι" is honey,
  not "μελιτζάνα"), and `|` separates alternatives ("φακεσ|φακη"). A key
  starting with `!` must *not* match ("γάλα σόγιας" is not cow's milk). An
  entry with several keys needs all of them ("ψωμ*", "ολικ*"). Entries
  matching more keys rank first.

  Extend by adding rows; a target that isn't in the catalogue is skipped.
  """
  import Ecto.Query

  alias Mehungry.Food.{Allergens, Ingredient}
  alias Mehungry.Repo

  @entries [
    {~w(παξιμαδ* κριθαρ*),
     [{"Bread, barley, toasted", "Κριθαρένιο ψωμί φρυγανισμένο (≈ παξιμάδι κριθαρένιο)"}]},
    {~w(φιστικ* αιγιν*), [{"Nuts, pistachio nuts, raw", "Φιστίκια Αιγίνης"}]},
    {~w(φυστικ* αιγιν*), [{"Nuts, pistachio nuts, raw", "Φιστίκια Αιγίνης"}]},
    {~w(ψωμ* ολικ*),
     [
       {"Bread, whole-wheat, commercially prepared", "Ψωμί ολικής άλεσης"},
       {"Bread, whole-wheat, commercially prepared, toasted", "Ψωμί ολικής άλεσης, φρυγανισμένο"}
     ]},
    {~w(γαλα* λακτοζ*),
     [
       {"Milk, lactose free, low fat (1%)", "Γάλα χωρίς λακτόζη 1%"},
       {"Milk, lactose free, whole", "Γάλα χωρίς λακτόζη, πλήρες"}
     ]},
    # Cow's milk (9-C): "γάλα" alone found soy/almond milk and infant formula.
    # Greek semi-skimmed is 1.5%; USDA has 1% and 2%, so both are offered and
    # labelled by their real fat content. Both USDA spellings are listed (SR
    # Legacy and FNDDS); whichever the catalogue holds is used.
    {~w(γαλα πληρ* !σογι* !αμυγδαλ* !βρωμ* !καρυδ* !ρυζ* !βρεφ* !σοκολατ* !κρεμ* !λακτοζ* !εβαπορ* !συμπυκν* !σκονη !κατσικ* !προβει*),
     [
       {"Milk, whole, 3.25% milkfat, with added vitamin D", "Γάλα πλήρες 3,5%"},
       {"Milk, whole", "Γάλα πλήρες 3,5%"}
     ]},
    {~w(γαλα ημιαποβουτυρ*|ημιαποβουτυρο|ελαφρ*|1|2 !σογι* !αμυγδαλ* !βρωμ* !καρυδ* !ρυζ* !βρεφ* !σοκολατ* !κρεμ* !λακτοζ* !εβαπορ* !συμπυκν* !σκονη !κατσικ* !προβει*),
     [
       {"Milk, lowfat, fluid, 1% milkfat, with added vitamin A and vitamin D", "Γάλα 1%"},
       {"Milk, low fat (1%)", "Γάλα 1%"},
       {"Milk, reduced fat, fluid, 2% milkfat, with added vitamin A and vitamin D", "Γάλα 2%"},
       {"Milk, reduced fat (2%)", "Γάλα 2%"}
     ]},
    {~w(γαλα αποβουτυρ*|0 !σογι* !αμυγδαλ* !βρωμ* !καρυδ* !ρυζ* !βρεφ* !σοκολατ* !κρεμ* !λακτοζ* !εβαπορ* !συμπυκν* !σκονη !κατσικ* !προβει*),
     [
       {"Milk, nonfat, fluid, with added vitamin A and vitamin D (fat free or skim)",
        "Γάλα αποβουτυρωμένο 0%"},
       {"Milk, fat free (skim)", "Γάλα αποβουτυρωμένο 0%"}
     ]},
    {~w(γαλα !σογι* !αμυγδαλ* !βρωμ* !καρυδ* !ρυζ* !βρεφ* !σοκολατ* !κρεμ* !λακτοζ* !εβαπορ* !συμπυκν* !σκονη !κατσικ* !προβει*),
     [
       {"Milk, lowfat, fluid, 1% milkfat, with added vitamin A and vitamin D", "Γάλα 1%"},
       {"Milk, low fat (1%)", "Γάλα 1%"},
       {"Milk, reduced fat, fluid, 2% milkfat, with added vitamin A and vitamin D", "Γάλα 2%"},
       {"Milk, reduced fat (2%)", "Γάλα 2%"},
       {"Milk, whole, 3.25% milkfat, with added vitamin D", "Γάλα πλήρες 3,5%"},
       {"Milk, whole", "Γάλα πλήρες 3,5%"},
       {"Milk, nonfat, fluid, with added vitamin A and vitamin D (fat free or skim)",
        "Γάλα αποβουτυρωμένο 0%"},
       {"Milk, fat free (skim)", "Γάλα αποβουτυρωμένο 0%"}
     ]},
    {~w(γιαουρτ* στραγγιστ*),
     [
       {"Yogurt, Greek, plain, lowfat", "Γιαούρτι στραγγιστό 2%"},
       {"Yogurt, Greek, plain, nonfat", "Γιαούρτι στραγγιστό 0%"},
       {"Yogurt, Greek, plain, whole milk", "Γιαούρτι στραγγιστό πλήρες"}
     ]},
    {~w(γραβιερ*), [{"Cheese, gruyere", "Γραβιέρα"}]},
    {~w(κεφιρ*), [{"Kefir", "Κεφίρ"}]},
    {~w(χορτ*),
     [
       {"Dandelion greens, cooked, boiled, drained, without salt", "Ραδίκια βραστά"},
       {"Amaranth leaves, cooked, boiled, drained, without salt", "Βλίτα βραστά"},
       {"Chicory greens, raw", "Ραδίκια (κιχώριο)"},
       {"Purslane, raw", "Γλιστρίδα"}
     ]},
    {~w(βλιτ*),
     [
       {"Amaranth leaves, cooked, boiled, drained, without salt", "Βλίτα βραστά"},
       {"Amaranth leaves, raw", "Βλίτα"}
     ]},
    {~w(ραδικ*),
     [
       {"Dandelion greens, cooked, boiled, drained, without salt", "Ραδίκια βραστά"},
       {"Dandelion greens, raw", "Ραδίκια"},
       {"Chicory greens, raw", "Ραδίκια (κιχώριο)"}
     ]},
    {~w(γλιστριδ*), [{"Purslane, raw", "Γλιστρίδα"}]},
    {~w(αντρακλ*), [{"Purslane, raw", "Γλιστρίδα (αντράκλα)"}]},
    {~w(παξιμαδ*), [{"Crackers, rusk toast", "Παξιμάδι"}]},
    {~w(αραπικ*),
     [
       {"Peanuts, all types, raw", "Αράπικα φιστίκια"},
       {"Peanuts, all types, dry-roasted, without salt", "Αράπικα φιστίκια, καβουρδισμένα"}
     ]},
    {~w(φιστικ*),
     [
       {"Peanuts, all types, raw", "Αράπικα φιστίκια"},
       {"Nuts, pistachio nuts, raw", "Φιστίκια Αιγίνης"}
     ]},
    {~w(φυστικ*),
     [
       {"Peanuts, all types, raw", "Αράπικα φιστίκια"},
       {"Nuts, pistachio nuts, raw", "Φιστίκια Αιγίνης"}
     ]},
    {~w(αυγο|αυγα|αυγου|αυγων),
     [
       {"Egg, whole, raw, fresh", "Αυγό, ολόκληρο, ωμό"},
       {"Egg, whole, cooked, hard-boiled", "Αυγό βραστό"}
     ]},
    # 10-E: USDA's "extra virgin" record (Foundation) has no energy figure and
    # only "Total fat (NLEA)" 93.7 g; "salad or cooking" (SR Legacy) has 884
    # kcal and 100 g fat. For nutrients they are the same oil.
    {~w(ελαιολαδ*), [{"Oil, olive, salad or cooking", "Ελαιόλαδο"}]},
    # 10-E: USDA's Foundation butters have no energy figure (hidden); these do.
    {~w(βουτυρο),
     [
       {"Butter, without salt", "Βούτυρο ανάλατο"},
       {"Butter, salted", "Βούτυρο αλατισμένο"}
     ]},
    {~w(φετα), [{"Cheese, feta", "Φέτα"}]},
    {~w(γιαουρτ*),
     [
       {"Yogurt, Greek, plain, lowfat", "Γιαούρτι στραγγιστό 2%"},
       {"Yogurt, Greek, plain, nonfat", "Γιαούρτι στραγγιστό 0%"}
     ]},
    {~w(φακεσ|φακη),
     [{"Lentils, mature seeds, cooked, boiled, without salt", "Φακές βρασμένες"}]},
    {~w(ρεβιθ*),
     [
       {"Chickpeas (garbanzo beans, bengal gram), mature seeds, cooked, boiled, without salt",
        "Ρεβίθια βρασμένα"}
     ]},
    {~w(φασολ*),
     [{"Beans, white, mature seeds, cooked, boiled, without salt", "Φασόλια λευκά βρασμένα"}]},
    {~w(φαβα),
     [
       {"Peas, split, mature seeds, cooked, boiled, without salt",
        "Φάβα (αρακάς σπαστός) βρασμένη"}
     ]},
    {~w(χταποδ*),
     [
       {"Mollusks, octopus, common, cooked, moist heat", "Χταπόδι βραστό"},
       {"Mollusks, octopus, common, raw", "Χταπόδι"}
     ]},
    {~w(σαρδελ*),
     [
       {"Fish, sardine, Atlantic, canned in oil, drained solids with bone",
        "Σαρδέλες κονσέρβα σε λάδι"}
     ]},
    {~w(γαυρ*), [{"Fish, anchovy, european, raw", "Γαύρος"}]},
    {~w(μελιτζαν*), [{"Eggplant, raw", "Μελιτζάνα"}]},
    {~w(κολοκυθακ*), [{"Squash, summer, zucchini, includes skin, raw", "Κολοκυθάκι"}]},
    {~w(μπαμι*), [{"Okra, raw", "Μπάμιες"}]},
    {~w(πρασο|πρασα), [{"Leeks, (bulb and lower leaf-portion), raw", "Πράσο"}]},
    {~w(αγκιναρ*), [{"Artichokes, (globe or french), raw", "Αγκινάρα"}]},
    {~w(σπανακ*), [{"Spinach, raw", "Σπανάκι"}]},
    {~w(ταχιν*), [{"Seeds, sesame butter, tahini, type of kernels unspecified", "Ταχίνι"}]},
    {~w(πλιγουρ*|μπλιγουρ*), [{"Bulgur, cooked", "Πλιγούρι μαγειρεμένο"}]},
    {~w(μελι), [{"Honey", "Μέλι"}]},
    {~w(συκα|συκο), [{"Figs, raw", "Σύκα"}, {"Figs, dried, uncooked", "Σύκα ξερά"}]},
    {~w(μανταριν*), [{"Tangerines, (mandarin oranges), raw", "Μανταρίνι"}]},
    {~w(ντοματ*), [{"Tomatoes, red, ripe, raw, year round average", "Ντομάτα"}]},
    {~w(κοτοπουλ* στηθ*),
     [
       {"Chicken, broilers or fryers, breast, meat only, cooked, roasted",
        "Στήθος κοτόπουλου, ψητό"}
     ]}
  ]

  @doc """
  `[%{id, name, label}]` for the catalogue foods `term` means in a Greek
  kitchen, best first: `name` is the catalogue's own (English) name, `label`
  the Greek one to show when the food has no verified Greek name. Public
  catalogue foods only; empty when nothing matches.
  """
  def lookup(term) when is_binary(term) do
    words = words(term)

    targets =
      @entries
      |> Enum.with_index()
      |> Enum.filter(fn {{keys, _}, _} -> Enum.all?(keys, &key_matches?(&1, words)) end)
      |> Enum.sort_by(fn {{keys, _}, index} -> {-positive_keys(keys), index} end)
      |> Enum.flat_map(fn {{_keys, targets}, _} -> targets end)
      |> Enum.uniq_by(&elem(&1, 0))

    resolve(targets)
  end

  def lookup(_term), do: []

  @doc """
  `%{ingredient_id => Greek label}` for those of `ingredient_ids` that are a
  curated kitchen food (9-C): the everyday name the nutritionist picked
  ("Φακές βρασμένες"), shown instead of the long translated USDA name
  ("Φακές, ώριμοι σπόροι, μαγειρεμένες…") on every surface that names the food.
  A food listed under several words keeps its first label.
  """
  def labels_by_id([]), do: %{}

  def labels_by_id(ingredient_ids) when is_list(ingredient_ids) do
    labels = labels_by_name()

    from(i in Ingredient,
      where: i.id in ^ingredient_ids and i.name in ^Map.keys(labels),
      select: {i.id, i.name}
    )
    |> Repo.all()
    |> Map.new(fn {id, name} -> {id, labels[name]} end)
  end

  @labels_by_name @entries
                  |> Enum.flat_map(fn {_keys, targets} -> targets end)
                  |> Enum.reduce(%{}, fn {name, label}, acc -> Map.put_new(acc, name, label) end)

  defp labels_by_name, do: @labels_by_name

  defp positive_keys(keys), do: Enum.count(keys, &(not String.starts_with?(&1, "!")))

  @doc "A word lower-cased, without accents, with ς as σ (how keys are written)."
  def normalize(word),
    do: word |> String.downcase() |> Allergens.strip_accents() |> String.replace("ς", "σ")

  defp words(term),
    do: term |> normalize() |> String.split(~r/[^\p{L}\d]+/u, trim: true)

  # A key may list alternatives ("φακεσ|φακη"): any one of them matches. A key
  # starting with "!" matches when none of its alternatives does.
  defp key_matches?("!" <> key, words), do: not key_matches?(key, words)

  defp key_matches?(key, words) do
    key |> String.split("|") |> Enum.any?(&alternative_matches?(&1, words))
  end

  defp alternative_matches?(key, words) do
    if String.ends_with?(key, "*") do
      stem = String.trim_trailing(key, "*")
      Enum.any?(words, &String.starts_with?(&1, stem))
    else
      key in words
    end
  end

  # The catalogue rows by exact name, keeping the order and the Greek labels.
  defp resolve([]), do: []

  defp resolve(targets) do
    names = Enum.map(targets, &elem(&1, 0))

    by_name =
      from(i in Ingredient,
        where: i.name in ^names and is_nil(i.user_id),
        select: {i.name, i.id}
      )
      |> Repo.all()
      |> Enum.reduce(%{}, fn {name, id}, acc -> Map.put_new(acc, name, id) end)

    # One food per label: where the catalogue holds a food twice (SR Legacy and
    # FNDDS), the first listed is offered, not two lines reading "Γάλα 1%".
    for({name, label} <- targets, id = by_name[name], do: %{id: id, name: name, label: label})
    |> Enum.uniq_by(& &1.label)
  end
end
