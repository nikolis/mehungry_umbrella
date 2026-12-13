defmodule MehungryWeb.JsonLdTest do
  use ExUnit.Case, async: true

  alias MehungryWeb.JsonLd

  test "escapes characters that could close the script block" do
    out = JsonLd.encode(%{"name" => "Pie</script><script>alert(1)</script> & co"})

    refute out =~ "<"
    refute out =~ ">"
    refute out =~ "&"
    assert Jason.decode!(out) == %{"name" => "Pie</script><script>alert(1)</script> & co"}
  end

  test "leaves URLs readable" do
    assert JsonLd.encode(%{"url" => "https://www.m3hungry.com/en/browse/1"}) ==
             ~s({"url":"https://www.m3hungry.com/en/browse/1"})
  end
end
