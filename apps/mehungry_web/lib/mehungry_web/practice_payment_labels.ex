defmodule MehungryWeb.PracticePaymentLabels do
  @moduledoc """
  Words for payments taken at the practice (worklist 6-F), shared by the
  Earnings page's unpaid list and the session dialog: the method names, the
  amount as typed in the reader's locale ("50,00" in Greek), and what a recorded
  payment says.
  """
  use Gettext, backend: MehungryWeb.Gettext

  @doc "The methods a nutritionist picks from (no charge has its own button)."
  def methods, do: ~w(cash card transfer)

  def method_label("cash"), do: gettext("Cash")
  def method_label("card"), do: gettext("Card")
  def method_label("transfer"), do: gettext("Bank transfer")
  def method_label("free"), do: gettext("No charge")
  def method_label(_), do: ""

  @doc "Cents as typed in an amount box: \"50,00\" in Greek, \"50.00\" otherwise; \"\" for nil."
  def amount_input(nil), do: ""

  def amount_input(cents) when is_integer(cents) do
    text = :erlang.float_to_binary(cents / 100, decimals: 2)

    if Gettext.get_locale(MehungryWeb.Gettext) == "el",
      do: String.replace(text, ".", ","),
      else: text
  end

  @doc "\"Paid €50.00 · cash\" / \"No charge\" for a recorded session."
  def recorded(%{practice_payment_method: "free"}), do: gettext("No charge")

  def recorded(%{practice_amount_cents: cents, practice_payment_method: method})
      when is_integer(cents),
      do:
        gettext("Paid %{amount} · %{method}",
          amount: MehungryWeb.NumFmt.euros(cents),
          method: String.downcase(method_label(method))
        )

  def recorded(_), do: nil
end
