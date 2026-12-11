defmodule MehungryWeb.SessionTitleTest do
  use ExUnit.Case, async: true

  alias MehungryWeb.SessionTitle

  @service %{name: "Follow-up visit"}

  test "a title the nutritionist wrote wins, even with a service" do
    assert SessionTitle.for_professional(%{title: "Lab results", service: @service}) ==
             "Lab results"
  end

  test "the booking default gives way to the service, else 'Consultation'" do
    assert SessionTitle.for_professional(%{title: "Consultation with Dr. A", service: @service}) ==
             "Follow-up visit"

    assert SessionTitle.for_professional(%{title: "Συνεδρία με Dr. A", service: nil}) ==
             "Consultation"

    assert SessionTitle.for_professional(%{
             title: "Consultation with Dr. A",
             service: %Ecto.Association.NotLoaded{}
           }) == "Consultation"

    assert SessionTitle.for_professional(%{title: "  ", service: nil}) == "Consultation"
  end

  test "the seeded intro description is shown in the viewer's language (9-B)" do
    seeded = %{description: Mehungry.Professionals.default_intro_description()}

    assert Gettext.with_locale(MehungryWeb.Gettext, "el", fn ->
             SessionTitle.service_description(seeded)
           end) == "Μια σύντομη δωρεάν κλήση για να δούμε αν ταιριάζουμε."

    assert SessionTitle.service_description(%{description: "Γνωριμία"}) == "Γνωριμία"
    assert SessionTitle.service_description(%{description: nil}) == nil
  end
end
