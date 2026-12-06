defmodule Mehungry.Professionals.AnthropometricsBmiClassTest do
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.Anthropometrics

  test "WHO adult BMI classes" do
    assert Anthropometrics.bmi_class(17.9) == :underweight
    assert Anthropometrics.bmi_class(18.5) == :normal
    assert Anthropometrics.bmi_class(24.9) == :normal
    assert Anthropometrics.bmi_class(25.0) == :overweight
    assert Anthropometrics.bmi_class(30.0) == :obese_1
    assert Anthropometrics.bmi_class(35.0) == :obese_2
    assert Anthropometrics.bmi_class(40.0) == :obese_3
    assert Anthropometrics.bmi_class(nil) == nil
  end
end
