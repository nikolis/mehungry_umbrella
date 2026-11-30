defmodule Mehungry.NutritionistWaitlistTest do
  use Mehungry.DataCase, async: true

  alias Mehungry.NutritionistWaitlist, as: Waitlist
  alias Mehungry.NutritionistWaitlist.Entry
  alias Mehungry.Repo

  defp attrs(overrides \\ %{}) do
    Map.merge(
      %{
        "email" => "Person@Example.com",
        "city" => "Athens",
        "topics" => ["", "blood_sugar", "weight"],
        "consent" => "true",
        "locale" => "el",
        "source" => "directory"
      },
      overrides
    )
  end

  describe "join/1" do
    test "stores the request with canonical email, token and stamped consent" do
      assert {:ok, %Entry{} = e} = Waitlist.join(attrs())

      assert e.canonical_email == "person@example.com"
      assert e.topics == ["blood_sugar", "weight"]
      assert e.status == "waiting"
      assert e.consent_version == Waitlist.consent_version()
      assert %DateTime{} = e.consent_given_at
      assert is_binary(e.unsubscribe_token) and byte_size(e.unsubscribe_token) > 20
    end

    test "consent is required" do
      assert {:error, cs} = Waitlist.join(attrs(%{"consent" => "false"}))
      assert %{consent: [_]} = errors_on(cs)
    end

    test "at least one known topic is required" do
      assert {:error, cs} = Waitlist.join(attrs(%{"topics" => [""]}))
      assert %{topics: [_]} = errors_on(cs)

      assert {:error, cs} = Waitlist.join(attrs(%{"topics" => ["diagnose_me"]}))
      assert %{topics: [_]} = errors_on(cs)
    end

    test "a city is required unless online is fine" do
      assert {:error, cs} = Waitlist.join(attrs(%{"city" => "  "}))
      assert %{city: [_]} = errors_on(cs)

      assert {:ok, e} = Waitlist.join(attrs(%{"city" => "", "online_ok" => "true"}))
      assert e.city == nil
      assert e.online_ok
    end

    test "re-joining with an alias of the same email updates the one row, keeps the token, resets status" do
      {:ok, first} = Waitlist.join(attrs(%{"email" => "jane.doe@gmail.com"}))
      {:ok, _} = Waitlist.set_status(first, "contacted")

      {:ok, again} =
        Waitlist.join(attrs(%{"email" => "janedoe+x@gmail.com", "topics" => ["kidney"]}))

      assert again.id == first.id
      assert again.unsubscribe_token == first.unsubscribe_token
      assert again.topics == ["kidney"]
      assert again.status == "waiting"
      assert Repo.aggregate(Entry, :count) == 1
    end
  end

  test "remove_by_token/1 deletes the entry and returns its email" do
    {:ok, e} = Waitlist.join(attrs())

    assert Waitlist.remove_by_token(e.unsubscribe_token) == "Person@Example.com"
    assert Waitlist.remove_by_token(e.unsubscribe_token) == nil
    assert Waitlist.remove_by_token(nil) == nil
  end

  test "set_status/2 stamps contacted_at once and rejects unknown statuses" do
    {:ok, e} = Waitlist.join(attrs())

    {:ok, contacted} = Waitlist.set_status(e, "contacted")
    assert %DateTime{} = contacted.contacted_at

    assert {:error, _} = Waitlist.set_status(contacted, "bogus")
  end

  test "list_entries/1 filters by status, topic and city; demand_summary/0 counts waiting demand" do
    {:ok, a} =
      Waitlist.join(attrs(%{"email" => "a@x.com", "city" => "athens", "topics" => ["weight"]}))

    {:ok, _} =
      Waitlist.join(
        attrs(%{"email" => "b@x.com", "city" => "Athens", "topics" => ["weight", "kidney"]})
      )

    {:ok, _} =
      Waitlist.join(
        attrs(%{
          "email" => "c@x.com",
          "city" => "",
          "online_ok" => "true",
          "topics" => ["sports"]
        })
      )

    {:ok, d} =
      Waitlist.join(attrs(%{"email" => "d@x.com", "city" => "Patras", "topics" => ["weight"]}))

    {:ok, _} = Waitlist.set_status(d, "matched")

    assert length(Waitlist.list_entries(%{topic: "weight"})) == 3
    assert length(Waitlist.list_entries(%{city: "ATHENS"})) == 2
    assert [%{id: id}] = Waitlist.list_entries(%{status: "matched"})
    assert id == d.id
    assert Waitlist.waiting_count() == 3

    summary = Waitlist.demand_summary()
    assert %{city: "Athens", topic: "weight", count: 2} = hd(summary)
    assert %{city: "Online", topic: "sports", count: 1} in summary
    refute Enum.any?(summary, &(&1.city == "Patras"))
    assert a.city == "athens"
  end

  test "purge_expired/1 deletes entries whose consent is past the 12-month window" do
    {:ok, old} = Waitlist.join(attrs(%{"email" => "old@x.com"}))
    {:ok, fresh} = Waitlist.join(attrs(%{"email" => "fresh@x.com"}))

    old
    |> Ecto.Changeset.change(
      consent_given_at: DateTime.add(DateTime.utc_now(:second), -400, :day)
    )
    |> Repo.update!()

    assert Waitlist.purge_expired() == 1
    assert Repo.get(Entry, fresh.id)
    refute Repo.get(Entry, old.id)
  end
end
