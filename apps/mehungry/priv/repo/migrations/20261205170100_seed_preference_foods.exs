defmodule Mehungry.Repo.Migrations.SeedPreferenceFoods do
  use Ecto.Migration

  # The starting list of foods for "Foods you enjoy". Admins edit it afterwards at
  # /professional/preference-foods. Match terms are word-start stems (EN + EL, with
  # and without the Greek accent) a "never" removes from AI plans.
  @foods [
    {"proteins", "Eggs", "Αυγά", "🥚", ~w(egg omelet frittata αυγ αβγ ομελέτ ομελετ)},
    {"proteins", "Chicken", "Κοτόπουλο", "🍗", ~w(chicken κοτόπουλ κοτοπουλ)},
    {"proteins", "Beef", "Μοσχάρι", "🥩", ~w(beef veal steak μοσχ)},
    {"proteins", "Pork", "Χοιρινό", "🥓", ~w(pork bacon ham χοιριν μπέικον μπεικον)},
    {"proteins", "Lamb & goat", "Αρνί & κατσίκι", "🍖", ~w(lamb goat αρν κατσικ)},
    {"proteins", "Minced meat", "Κιμάς", "🍔",
     ~w(mince minced meatball burger κιμά κιμα κεφτ μπιφτέκ μπιφτεκ)},
    {"proteins", "Fish", "Ψάρι", "🐟",
     ~w(fish salmon cod tuna sardine anchov sea_bass bream ψάρ ψαρ σολομ μπακαλιάρ μπακαλιαρ τόνο τονο σαρδέλ σαρδελ γαύρ γαυρ λαβράκ λαβρακ τσιπούρ τσιπουρ)},
    {"proteins", "Shrimp & seafood", "Γαρίδες & θαλασσινά", "🦐",
     ~w(shrimp prawn mussel squid calamari seafood γαρίδ γαριδ μύδ μυδ καλαμάρ καλαμαρ θαλασσιν)},
    {"proteins", "Octopus", "Χταπόδι", "🐙", ~w(octopus χταπόδ χταποδ)},
    {"proteins", "Lentils", "Φακές", "🫘", ~w(lentil φακ)},
    {"proteins", "Chickpeas", "Ρεβίθια", "🫘",
     ~w(chickpea garbanzo hummus ρεβίθ ρεβιθ χούμους χουμους)},
    {"proteins", "Beans", "Φασόλια", "🫘", ~w(bean fasolada φασόλ φασολ γίγαντ γιγαντ)},
    {"starches", "Bread", "Ψωμί", "🍞", ~w(bread toast pita ψωμ τοστ πίτα πιτα)},
    {"starches", "Pasta", "Ζυμαρικά", "🍝",
     ~w(pasta spaghetti penne orzo macaroni ζυμαρικ μακαρόν μακαρον κριθαράκ κριθαρακ)},
    {"starches", "Rice", "Ρύζι", "🍚", ~w(rice risotto pilaf ρύζ ρυζ ριζότ ριζοτ πιλάφ πιλαφ)},
    {"starches", "Potato", "Πατάτα", "🥔", ~w(potato πατάτ πατατ)},
    {"starches", "Oats", "Βρώμη", "🥣", ~w(oat porridge βρώμ βρωμ)},
    {"starches", "Trahanas", "Τραχανάς", "🌾", ~w(trahana τραχαν)},
    {"starches", "Rusks", "Παξιμάδι", "🥖", ~w(rusk dakos paximadi παξιμάδ παξιμαδ ντάκο ντακο)},
    {"vegetables", "Tomato", "Ντομάτα", "🍅", ~w(tomato ντομάτ ντοματ)},
    {"vegetables", "Aubergine", "Μελιτζάνα", "🍆",
     ~w(aubergine eggplant melitzan μελιτζάν μελιτζαν)},
    {"vegetables", "Courgette", "Κολοκυθάκι", "🥒", ~w(courgette zucchini κολοκυθ)},
    {"vegetables", "Spinach & greens", "Σπανάκι & χόρτα", "🥬",
     ~w(spinach greens chard σπανάκ σπανακ χόρτ χορτ βλίτ βλιτ)},
    {"vegetables", "Peppers", "Πιπεριές", "🫑",
     ~w(bell_pepper peppers πιπεριά πιπερια πιπεριές πιπεριες)},
    {"vegetables", "Broccoli & cauliflower", "Μπρόκολο & κουνουπίδι", "🥦",
     ~w(broccoli cauliflower μπρόκολ μπροκολ κουνουπίδ κουνουπιδ)},
    {"vegetables", "Mushrooms", "Μανιτάρια", "🍄", ~w(mushroom μανιτάρ μανιταρ)},
    {"vegetables", "Okra", "Μπάμιες", "🌿", ~w(okra μπάμι μπαμι)},
    {"fruit", "Apple", "Μήλο", "🍎", ~w(apple μήλ μηλ)},
    {"fruit", "Orange & citrus", "Πορτοκάλι & εσπεριδοειδή", "🍊",
     ~w(orange mandarin grapefruit πορτοκάλ πορτοκαλ μανταρίν μανταριν)},
    {"fruit", "Banana", "Μπανάνα", "🍌", ~w(banana μπανάν μπαναν)},
    {"fruit", "Grapes", "Σταφύλι", "🍇", ~w(grape raisin σταφύλ σταφυλ σταφίδ σταφιδ)},
    {"fruit", "Watermelon & melon", "Καρπούζι & πεπόνι", "🍉",
     ~w(watermelon melon καρπούζ καρπουζ πεπόν πεπον)},
    {"fruit", "Berries", "Μούρα", "🍓",
     ~w(strawberr blueberr raspberr berry φράουλ φραουλ μύρτιλ μυρτιλ)},
    {"dairy", "Feta", "Φέτα", "🧀", ~w(feta φέτα φετα)},
    {"dairy", "Greek yogurt", "Γιαούρτι", "🥛", ~w(yogurt yoghurt γιαούρτ γιαουρτ)},
    {"dairy", "Milk", "Γάλα", "🥛", ~w(milk γάλα γαλα)},
    {"dairy", "Yellow cheese", "Κίτρινο τυρί", "🧀",
     ~w(cheese graviera kasseri cheddar gouda γραβιέρ γραβιερ κασέρ κασερ κεφαλοτύρ κεφαλοτυρ)},
    {"fats_spreads", "Olive oil", "Ελαιόλαδο", "🫒", ~w(olive_oil ελαιόλαδ ελαιολαδ)},
    {"fats_spreads", "Butter", "Βούτυρο", "🧈", ~w(butter βούτυρ βουτυρ)},
    {"fats_spreads", "Tahini", "Ταχίνι", "🥜", ~w(tahini ταχίν ταχιν)},
    {"fats_spreads", "Peanut butter", "Φυστικοβούτυρο", "🥜",
     ~w(peanut_butter φυστικοβούτυρ φυστικοβουτυρ)},
    {"fats_spreads", "Nuts", "Ξηροί καρποί", "🌰",
     ~w(almond walnut hazelnut cashew pistachio αμύγδαλ αμυγδαλ καρύδ καρυδ φουντούκ φουντουκ κάσιου κασιου φιστίκ φιστικ)},
    {"fats_spreads", "Olives", "Ελιές", "🫒", ~w(olives kalamata ελιές ελιες)},
    {"sweets_snacks", "Chocolate", "Σοκολάτα", "🍫",
     ~w(chocolate cocoa σοκολάτ σοκολατ κακά κακα)},
    {"sweets_snacks", "Honey", "Μέλι", "🍯", ~w(honey μέλι μελι)},
    {"sweets_snacks", "Pastries & cakes", "Γλυκά & κέικ", "🥐",
     ~w(cake pastry croissant cookie baklava κέικ κεικ κρουασάν κρουασαν μπισκότ μπισκοτ μπακλαβ)},
    {"sweets_snacks", "Crisps & salty snacks", "Πατατάκια & αλμυρά σνακ", "🥨",
     ~w(crisps potato_chips pretzel πατατάκ πατατακ)},
    {"drinks", "Coffee", "Καφές", "☕", ~w(coffee espresso frappe καφ φραπ)},
    {"drinks", "Fruit juice", "Χυμός φρούτων", "🧃", ~w(juice χυμ)},
    {"drinks", "Soft drinks", "Αναψυκτικά", "🥤", ~w(soda cola lemonade αναψυκτικ)},
    {"drinks", "Wine & beer", "Κρασί & μπίρα", "🍷", ~w(wine beer κρασ μπίρ μπιρ)}
  ]

  def up do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    rows =
      @foods
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.flat_map(fn {_group, foods} ->
        foods
        |> Enum.with_index(1)
        |> Enum.map(fn {{group, en, el, emoji, terms}, pos} ->
          %{
            group: group,
            label_en: en,
            label_el: el,
            emoji: emoji,
            # "_" stands for a space inside one term ("olive_oil" → "olive oil").
            match_terms: Enum.map(terms, &String.replace(&1, "_", " ")),
            position: pos,
            active: true,
            inserted_at: now,
            updated_at: now
          }
        end)
      end)

    repo().insert_all("preference_foods", rows)
  end

  def down do
    execute("DELETE FROM preference_foods")
  end
end
