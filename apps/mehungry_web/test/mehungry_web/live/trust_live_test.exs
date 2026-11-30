defmodule MehungryWeb.TrustLiveTest do
  use MehungryWeb.ConnCase, async: true

  describe "/about" do
    test "dead render names the operator, the disclaimer and the correction path", %{conn: conn} do
      html = conn |> get("/en/about") |> html_response(200)

      assert html =~ "About M3Hungry"
      assert html =~ "Nikolaos Galerakis"
      assert html =~ ~s(id="disclaimer")
      assert html =~ ~s(id="corrections")
      assert html =~ "mailto:nikolisgal@gmail.com?subject=Correction"
      assert html =~ ~s("@type":"AboutPage")
      assert html =~ ~s(<link rel="canonical" href="https://www.m3hungry.com/en/about">)
      assert html =~ ~s(<meta name="robots" content="index, follow")
    end

    test "Greek version is written in Greek", %{conn: conn} do
      html = conn |> get("/el/about") |> html_response(200)

      assert html =~ "Σχετικά με το M3Hungry"
      assert html =~ "Ιατρική αποποίηση ευθύνης"
      assert html =~ ~s(<html lang="el")
    end
  end

  describe "/methodology" do
    test "documents every data source in both languages", %{conn: conn} do
      html = conn |> get("/en/methodology") |> html_response(200)

      for anchor <- ~w(nutrition badges research recipes images) do
        assert html =~ ~s(id="#{anchor}")
      end

      assert html =~ "USDA FoodData Central"
      assert html =~ "1169/2011"
      assert html =~ "PubMed"

      el = conn |> get("/el/methodology") |> html_response(200)
      assert el =~ "Πώς λειτουργούν τα δεδομένα μας"
    end
  end

  test "both pages are in the sitemap", %{conn: conn} do
    xml = conn |> get("/sitemap.xml") |> response(200)
    assert xml =~ "https://www.m3hungry.com/en/about"
    assert xml =~ "https://www.m3hungry.com/el/methodology"
  end
end
