defmodule MehungryWeb.Csv do
  @moduledoc """
  How the workspace writes a CSV file a nutritionist downloads (the payments
  list, C-3; the client list and a client's visits, C-7).

  The file follows the page's language, because that is how the spreadsheet on
  the same computer reads it: Greek gets `;` between fields and a decimal comma,
  English gets `,` and a dot. It opens with a UTF-8 byte-order mark (Excel then
  reads Greek names correctly), ends lines with CRLF, and quotes every field.

  A text cell that starts with `=`, `+`, `-`, `@`, a tab or a carriage return
  gets a leading `'`, so a client named `=HYPERLINK(...)` is never run as a
  formula. Amount and number cells are ours and are left alone (a refunded
  row's net is a real negative number).

  Cells:

    * `{:text, string}` — guarded and quoted (nil → empty);
    * `{:amount, cents}` — two decimals (nil → 0.00);
    * `{:number, number}` — an integer as it is, a float without trailing
      zeros (nil → empty).
  """

  @bom <<0xEF, 0xBB, 0xBF>>

  @doc """
  Encode `rows` (lists of cells, the header first) as the file's bytes. Uses
  the Gettext process locale for the separator and the decimal mark.
  """
  def encode(rows) do
    greek? = Gettext.get_locale(MehungryWeb.Gettext) == "el"
    sep = if greek?, do: ";", else: ","

    body =
      Enum.map(rows, fn cells ->
        [cells |> Enum.map(&cell(&1, greek?)) |> Enum.intersperse(sep), "\r\n"]
      end)

    IO.iodata_to_binary([@bom, body])
  end

  defp cell({:amount, cents}, greek?) do
    text = :erlang.float_to_binary((cents || 0) / 100, decimals: 2)
    quote_cell(decimal_mark(text, greek?))
  end

  defp cell({:number, nil}, _greek?), do: quote_cell("")
  defp cell({:number, n}, _greek?) when is_integer(n), do: quote_cell(Integer.to_string(n))

  defp cell({:number, n}, greek?) when is_float(n) do
    text = n |> Float.to_string() |> String.replace_suffix(".0", "")
    quote_cell(decimal_mark(text, greek?))
  end

  defp cell({:text, text}, _greek?), do: text |> to_string() |> guard() |> quote_cell()

  defp decimal_mark(text, true), do: String.replace(text, ".", ",")
  defp decimal_mark(text, false), do: text

  defp guard(<<first, _::binary>> = text) when first in [?=, ?+, ?-, ?@, ?\t, ?\r],
    do: "'" <> text

  defp guard(text), do: text

  defp quote_cell(text), do: [?", String.replace(text, "\"", "\"\""), ?"]
end
