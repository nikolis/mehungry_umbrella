defmodule MehungryWeb.NutritionistLive.GreekExchangePrintTest do
  @moduledoc """
  Worklist 7-C (exchanges): a Greek printout shows Greek household measures or
  grams — never "1/3 cup" — notes what a household milk portion really holds,
  and a lactose-intolerant client keeps strained yogurt, kefir and lactose-free
  milk while ordinary milk is left out.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.FoodFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Food.{ExchangeFood, IngredientNutrient, Nutrient}
  alias Mehungry.Professionals.TutorClientAssignment

  defp food(name, group, grams, attrs, per_100g \\ %{}) do
    ingredient = ingredient_fixture(%{name: "#{name} #{System.unique_integer()}"})

    for {nutrient_name, amount} <- per_100g do
      nutrient =
        Repo.get_by(Nutrient, name: nutrient_name) || Repo.insert!(%Nutrient{name: nutrient_name})

      Repo.insert!(%IngredientNutrient{
        ingredient_id: ingredient.id,
        nutrient_id: nutrient.id,
        amount: amount
      })
    end

    Repo.insert!(
      struct(
        ExchangeFood,
        Map.merge(%{group: group, portion_g: grams, ingredient_id: ingredient.id}, attrs)
      )
    )
  end

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, record} = Professionals.set_client_allergies(record, %{"intolerances" => ["lactose"]})
    {:ok, _} = Professionals.set_exchange_plan(record, %{"milk" => "2", "starch" => "6"})

    food(
      "Yogurt, Greek, plain, lowfat",
      "milk",
      200.0,
      %{
        name_en: "Strained yogurt 2%",
        name_el: "Γιαούρτι στραγγιστό 2%",
        measure_en: "1 pot",
        measure_el: "1 κεσεδάκι"
      },
      %{"Carbohydrate, by difference" => 4.0, "Protein" => 10.0, "Total lipid (fat)" => 2.0}
    )

    food("Milk, lactose free, low fat (1%)", "milk", 250.0, %{
      name_en: "Milk, lactose-free",
      name_el: "Γάλα χωρίς λακτόζη",
      measure_en: "1 glass",
      measure_el: "1 ποτήρι"
    })

    food("Milk, reduced fat (2%)", "milk", 250.0, %{
      name_en: "Milk, semi-skimmed",
      name_el: "Γάλα ημιαποβουτυρωμένο",
      measure_en: "1 glass",
      measure_el: "1 ποτήρι"
    })

    food("Rice, white, cooked, no added fat", "starch", 55.0, %{
      name_en: "Rice, cooked",
      name_el: "Ρύζι, μαγειρεμένο",
      measure_en: "1/3 cup",
      measure_el: nil
    })

    %{conn: log_in_user(conn, pro), client: client}
  end

  test "Greek measures or grams, the household note, lactose-free dairy kept", ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/print?lang=el")

    lists = view |> element("#plan-exchanges") |> render()
    assert lists =~ "Ρύζι, μαγειρεμένο — 55 g"
    refute lists =~ "cup"
    assert lists =~ "Γιαούρτι στραγγιστό 2% — 1 κεσεδάκι (200 g)"
    assert lists =~ "Γάλα χωρίς λακτόζη — 1 ποτήρι (250 g)"
    refute lists =~ "Γάλα ημιαποβουτυρωμένο —"

    note = view |> element("#exchange-household-note") |> render()
    assert note =~ "Γιαούρτι στραγγιστό 2% (200 g)"
    assert note =~ "20 g"
    assert view |> element("#exchange-allergy-note") |> render() =~ "Γάλα ημιαποβουτυρωμένο"
  end
end
