defmodule MehungryWeb.JsonLd do
  @moduledoc """
  Encodes structured data for a `<script type="application/ld+json">` block.

  The data holds user text (recipe titles, descriptions, author names), and the
  block is written with `raw/1`, so a title like `</script><script>…` would
  close the block and run as script (security worklist S1-02). Plain
  `Jason.encode!/1` leaves `<` untouched. This escapes `<`, `>` and `&` as
  `\\u003c`, `\\u003e`, `\\u0026` — still valid JSON that decodes to the same
  text — and leaves `/` alone so URLs stay readable.
  """

  @spec encode(term()) :: String.t()
  def encode(data) do
    data
    |> Jason.encode!()
    |> String.replace("<", "\\u003c")
    |> String.replace(">", "\\u003e")
    |> String.replace("&", "\\u0026")
  end
end
