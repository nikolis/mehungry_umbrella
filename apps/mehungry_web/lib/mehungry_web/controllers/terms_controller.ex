defmodule MehungryWeb.TermsController do
  use MehungryWeb, :controller

  def index(conn, _params) do
    # The consultation-payment terms (§6) are shown only while online payment
    # is switched on, so the page never describes charges that cannot happen.
    conn
    |> put_view(MehungryWeb.TermsHTML)
    |> render(:index, payments_enabled: Mehungry.Professionals.consultation_payments_enabled?())
  end
end
