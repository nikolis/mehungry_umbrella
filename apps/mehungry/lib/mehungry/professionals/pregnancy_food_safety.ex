defmodule Mehungry.Professionals.PregnancyFoodSafety do
  @moduledoc """
  Food safety in pregnancy (worklist 10-A), for the client's handout and hub in
  pregnancy mode: what to avoid and why, written from EFSA and the Hellenic
  Food Authority (ΕΦΕΤ) guidance — listeria (cold cured and deli meats, pâté,
  unpasteurised milk and soft mould-ripened cheeses, cold-smoked fish),
  toxoplasma and salmonella (raw or undercooked meat, fish and eggs), vitamin A
  (liver), mercury (swordfish, shark, large tuna), caffeine (EFSA: up to
  200 mg a day) and alcohol (none). Pure: no Ecto.

  `unsafe?/1` spots the foods to keep off a pregnant client's exchange lists
  by name (English or Greek).
  """

  @unsafe [
    ~r/\b(ham|salami|bologna|mortadella|pastrami|pâté|pate|liver|liverwurst|deli|luncheon|cold cuts?|frankfurter|hot dogs?)\b/iu,
    ~r/\bturkey\b.*\b(slices?|sliced|deli|breast meat, sliced)\b/iu,
    ~r/\bsmoked\b.*\b(salmon|trout|mackerel|fish)\b/iu,
    ~r/(ζαμπόν|σαλάμι|μορταδέλα|παστράμι|πατέ|συκώτ|αλλαντικ|λουκάνικ)/iu,
    ~r/γαλοπούλα.*φέτ/iu,
    ~r/καπνιστ.*(σολομ|πέστροφ|σκουμπρ|ψάρ)/iu
  ]

  @doc "Whether any of `names` is a food to avoid in pregnancy (deli meats, pâté, liver, cold-smoked fish)."
  def unsafe?(names) when is_list(names),
    do: Enum.any?(names, fn n -> is_binary(n) and Enum.any?(@unsafe, &Regex.match?(&1, n)) end)

  def unsafe?(name) when is_binary(name), do: unsafe?([name])
  def unsafe?(_), do: false

  @doc "The advice lines, in `locale` (\"el\" or English)."
  def advice("el") do
    [
      "Αλλαντικά και κρύα κρέατα (ζαμπόν, γαλοπούλα σε φέτες, σαλάμι) και πατέ: μόνο αφού ζεσταθούν μέχρι να αχνίζουν (λιστέρια).",
      "Μη παστεριωμένο γάλα και τυριά, και μαλακά τυριά με μούχλα (μπρι, καμαμπέρ, μπλε): όχι, εκτός αν είναι καλά μαγειρεμένα.",
      "Ωμό ή μισοψημένο κρέας, ψάρι (σούσι, κρύο καπνιστό ψάρι) και αβγά με ρευστό κρόκο: όχι.",
      "Συκώτι και προϊόντα συκωτιού: όχι (πολλή βιταμίνη Α).",
      "Ξιφίας, καρχαρίας και μεγάλος τόνος: όχι (υδράργυρος). Άλλα ψάρια 2–3 φορές την εβδομάδα.",
      "Καφεΐνη έως 200 mg την ημέρα (περίπου 2 φλιτζάνια καφέ). Αλκοόλ: καθόλου.",
      "Πλένετε καλά φρούτα, λαχανικά και χόρτα."
    ]
  end

  def advice(_locale) do
    [
      "Cured and cold meats (ham, sliced turkey, salami) and pâté: only heated until steaming hot (listeria).",
      "Unpasteurised milk and cheese, and soft mould-ripened or blue cheese (brie, camembert): no, unless well cooked.",
      "Raw or undercooked meat, fish (sushi, cold-smoked fish) and eggs with a runny yolk: no.",
      "Liver and liver products: no (too much vitamin A).",
      "Swordfish, shark and large tuna: no (mercury). Other fish 2–3 times a week.",
      "Caffeine up to 200 mg a day (about 2 cups of coffee). Alcohol: none.",
      "Wash fruit, vegetables and greens well."
    ]
  end
end
