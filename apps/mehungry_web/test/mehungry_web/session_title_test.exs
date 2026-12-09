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
end
