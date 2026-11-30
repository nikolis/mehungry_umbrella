defmodule MehungryWeb.AccordionComponentTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MehungryWeb.AccordionComponent

  defp render_items(items) do
    render_component(&AccordionComponent.accordion/1, items: items, accordion_id: "t")
  end

  test "large amounts never render in scientific notation, units are abbreviated" do
    html =
      render_items([
        %{"name" => "Sodium, Na", "amount" => 5400.0, "measurement_unit" => "milligram"}
      ])

    assert html =~ "5400.0 mg"
    refute html =~ "e3"
    refute html =~ "milligram"
  end

  test "small amounts keep their precision, zero is a plain 0" do
    html =
      render_items([
        %{"name" => "Iron, Fe", "amount" => 0.25, "measurement_unit" => "milligram"},
        %{"name" => "Vitamin D", "amount" => 0.0, "measurement_unit" => "microgram"}
      ])

    assert html =~ "0.250 mg"
    assert html =~ "0 µg"
  end

  test "format_amount/1" do
    assert AccordionComponent.format_amount(0) == "0"
    assert AccordionComponent.format_amount(0.0) == "0"
    assert AccordionComponent.format_amount(12) == "12"
    assert AccordionComponent.format_amount(391.66) == "391.7"
    assert AccordionComponent.format_amount(6397.7) == "6397.7"
  end
end
