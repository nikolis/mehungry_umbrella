defmodule Mehungry.Professionals.DecimalComma do
  @moduledoc """
  Accepts a decimal comma in typed measurements (worklist P2-01): a Greek
  nutritionist types `77,3`, which Ecto's float cast would reject. Applied to
  the measurement fields of intakes and visits before casting, so the web form
  and the REST API both take either mark.
  """

  @comma_number ~r/^\s*-?\d+,\d+\s*$/

  @doc "`attrs` with `\"77,3\"` turned into `\"77.3\"` for each of `fields`."
  def normalize(attrs, fields) when is_map(attrs) do
    keys = fields ++ Enum.map(fields, &Atom.to_string/1)

    Map.new(attrs, fn
      {k, v} when is_binary(v) ->
        if k in keys and Regex.match?(@comma_number, v),
          do: {k, String.replace(v, ",", ".")},
          else: {k, v}

      other ->
        other
    end)
  end

  def normalize(attrs, _fields), do: attrs
end
