defmodule Mehungry.Professionals.CancellationPolicyTest do
  use ExUnit.Case, async: false

  alias Mehungry.Professionals
  alias Mehungry.Professionals.CancellationPolicy

  @now ~N[2026-12-21 10:00:00]

  defp at(seconds), do: NaiveDateTime.add(@now, seconds, :second)

  describe "refund_cents/5" do
    for {key, full, half} <- [{"flexible", 12, 2}, {"standard", 24, 4}, {"strict", 48, 12}] do
      @key key
      @full full
      @half half

      test "#{key}: #{full}h / #{half}h limits, €50 with a €3 fee" do
        rule = CancellationPolicy.rule(@key)
        assert rule.full_hours == @full
        assert rule.half_hours == @half

        refund = fn seconds ->
          CancellationPolicy.refund_cents(rule, 5000, 300, at(seconds), @now)
        end

        assert refund.(@full * 3600 + 1) == 4700
        assert refund.(@full * 3600) == 4700
        assert refund.(@full * 3600 - 1) == 2500
        assert refund.(@half * 3600 + 1) == 2500
        assert refund.(@half * 3600) == 2500
        assert refund.(@half * 3600 - 1) == 0
        assert refund.(-60) == 0
      end

      test "#{key}: the half tier is capped at amount − fee on a €1 booking" do
        rule = CancellationPolicy.rule(@key)

        refund = fn seconds ->
          CancellationPolicy.refund_cents(rule, 100, 55, at(seconds), @now)
        end

        assert refund.(@full * 3600) == 45
        assert refund.(@half * 3600) == 45
        assert refund.(@half * 3600 - 1) == 0
      end
    end
  end

  describe "rule/1 and for_profile/1" do
    test "an unknown key and nil give the standard rule" do
      assert %{key: "standard", full_hours: 24, half_hours: 4} = CancellationPolicy.rule("none")
      assert %{key: "standard", full_hours: 24, half_hours: 4} = CancellationPolicy.rule(nil)
      assert %{key: "standard"} = CancellationPolicy.for_profile(nil)
      assert %{key: "strict"} = CancellationPolicy.for_profile(%{cancellation_policy: "strict"})
    end

    test "the platform readers still return the config values" do
      assert Professionals.free_cancel_hours() == 24
      assert Professionals.partial_refund_hours() == 4
    end
  end

  describe "for_appointment/1" do
    setup do
      prev_full = Application.get_env(:mehungry, :consultation_free_cancel_hours)
      prev_half = Application.get_env(:mehungry, :consultation_partial_refund_hours)

      on_exit(fn ->
        restore(:consultation_free_cancel_hours, prev_full)
        restore(:consultation_partial_refund_hours, prev_half)
      end)
    end

    test "no snapshot → the platform rule from config" do
      assert %{full_hours: 24, half_hours: 4} =
               CancellationPolicy.for_appointment(%{
                 cancel_full_refund_hours: nil,
                 cancel_half_refund_hours: nil
               })

      Application.put_env(:mehungry, :consultation_free_cancel_hours, 36)
      Application.put_env(:mehungry, :consultation_partial_refund_hours, 6)

      assert %{full_hours: 36, half_hours: 6} = CancellationPolicy.for_appointment(%{})
    end

    test "only one of the two hours → the platform rule" do
      assert %{full_hours: 24, half_hours: 4} =
               CancellationPolicy.for_appointment(%{
                 cancel_full_refund_hours: 48,
                 cancel_half_refund_hours: nil
               })
    end

    test "both hours → the snapshot" do
      assert %{key: nil, full_hours: 48, half_hours: 12} =
               CancellationPolicy.for_appointment(%{
                 cancel_full_refund_hours: 48,
                 cancel_half_refund_hours: 12
               })
    end
  end

  defp restore(key, nil), do: Application.delete_env(:mehungry, key)
  defp restore(key, value), do: Application.put_env(:mehungry, key, value)
end
