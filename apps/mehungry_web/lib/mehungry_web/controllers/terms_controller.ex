defmodule MehungryWeb.TermsController do
  use MehungryWeb, :controller

  alias Mehungry.Professionals.CancellationPolicy

  def index(conn, _params) do
    # The consultation-payment terms (§6) are shown only while online payment
    # is switched on, so the page never describes charges that cannot happen.
    conn
    |> put_view(MehungryWeb.TermsHTML)
    |> render(:index,
      payments_enabled: Mehungry.Professionals.consultation_payments_enabled?(),
      # The three cancellation rules a nutritionist can choose from (D-12): the
      # page prints their hours, so it cannot drift from the refund code.
      policies: Enum.map(CancellationPolicy.keys(), &CancellationPolicy.rule/1)
    )
  end
end
