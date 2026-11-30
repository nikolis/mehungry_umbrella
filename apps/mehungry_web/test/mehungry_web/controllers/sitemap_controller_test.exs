defmodule MehungryWeb.SitemapControllerTest do
  use MehungryWeb.ConnCase, async: true

  test "GET /sitemap.xml includes the curated nutrient-claim filter pages", %{conn: conn} do
    body = conn |> get("/sitemap.xml") |> response(200)

    assert body =~ "/search/nutrient/iron"
    assert body =~ "/search/nutrient/vitamin-c"
    # Localized alternate (hreflang) entries are emitted for each.
    assert body =~ "/el/search/nutrient/iron"
  end

  test "lists the /welcome landing page in both locales", %{conn: conn} do
    body = conn |> get("/sitemap.xml") |> response(200)

    assert body =~ "<loc>https://www.m3hungry.com/en/welcome</loc>"
    assert body =~ "<loc>https://www.m3hungry.com/el/welcome</loc>"
  end

  describe "food pages" do
    defp species_fixture(name) do
      {:ok, species} =
        Mehungry.Food.FoundementalFoods.create_species(%{
          name: name,
          scientific_name: "Testus #{name}",
          family: "Testaceae"
        })

      species
    end

    defp translate(species, greek_name) do
      Mehungry.Languages.ensure_language("el")

      %Mehungry.Food.FoundementalFoodSpeciesTranslation{}
      |> Mehungry.Food.FoundementalFoodSpeciesTranslation.changeset(%{
        foundemental_species_id: species.id,
        language_name: "el",
        name: greek_name
      })
      |> Mehungry.Repo.insert!()
    end

    test "the el entry uses the Greek canonical slug, percent-encoded", %{conn: conn} do
      uniq = System.unique_integer([:positive])
      sp = species_fixture("Cowpeasq#{uniq}")
      translate(sp, "Αμπελοφάσουλαq#{uniq}")

      body = conn |> get("/sitemap.xml") |> response(200)
      el_url = "https://www.m3hungry.com" <> URI.encode("/el/foods/Αμπελοφάσουλαq#{uniq}")

      assert body =~ "<loc>https://www.m3hungry.com/en/foods/Cowpeasq#{uniq}</loc>"
      assert body =~ "<loc>#{el_url}</loc>"
      assert body =~ ~s(hreflang="el" href="#{el_url}")
      # The English slug under /el/ is not canonical, so it's never listed.
      refute body =~ "/el/foods/Cowpeasq#{uniq}<"
    end

    test "species whose names collapse to one slug are listed once", %{conn: conn} do
      uniq = System.unique_integer([:positive])
      species_fixture("Cabbageq#{uniq}")
      species_fixture("Cabbageq#{uniq} ")

      body = conn |> get("/sitemap.xml") |> response(200)
      loc = "<loc>https://www.m3hungry.com/en/foods/Cabbageq#{uniq}</loc>"

      assert body |> String.split(loc) |> length() == 2
    end
  end
end
