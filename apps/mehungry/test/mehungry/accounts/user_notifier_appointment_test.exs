defmodule Mehungry.Accounts.UserNotifierAppointmentTest do
  @moduledoc """
  The appointment emails are localized to the recipient's language via an
  explicit `locale` arg (the core app has no Gettext backend). These assert the
  subject + body switch between English and Greek, and that the `.ics` calendar
  summary follows suit.
  """
  use ExUnit.Case, async: true

  alias Mehungry.Accounts.UserNotifier
  alias Mehungry.Accounts.User
  alias Mehungry.Professionals.Appointment

  defp appointment do
    %Appointment{
      id: 1,
      scheduled_at: ~N[2026-01-05 14:00:00],
      ends_at: ~N[2026-01-05 15:00:00],
      notes: nil,
      meeting_url: nil,
      title: "Consultation",
      client: %User{id: 1, email: "client@example.com"},
      professional: %User{id: 2, email: "pro@example.com"}
    }
  end

  describe "deliver_appointment_accepted/4" do
    test "English by default" do
      {:ok, email} =
        UserNotifier.deliver_appointment_accepted(appointment(), "Dr Smith", "https://x", "en")

      assert email.subject == "Your Mehungry appointment is confirmed"
      assert email.html_body =~ "Your appointment with"
      assert email.html_body =~ "Monday 5 January 2026"
      assert email.html_body =~ "play.google.com/store/apps/details?id=com.mehungry.app&hl=en"
      assert email.text_body =~ "utm_medium%3Dappointment_accepted_email"

      assert email.html_body =~
               "apps.apple.com/app/m3hungry/id6829215390?ct=email-appointment_accepted_email"

      assert email.text_body =~ "apps.apple.com/app/m3hungry/id6829215390"
    end

    test "Greek when locale is el (subject, body, date, and .ics summary)" do
      {:ok, email} =
        UserNotifier.deliver_appointment_accepted(appointment(), "Dr Smith", "https://x", "el")

      assert email.subject == "Το ραντεβού σας στο Mehungry επιβεβαιώθηκε"
      assert email.html_body =~ "Το ραντεβού σας με τον/την"
      assert email.html_body =~ "Δευτέρα 5 Ιανουαρίου 2026"
      assert email.html_body =~ "id=com.mehungry.app&hl=el"

      ics = Enum.find(email.attachments, &(&1.filename == "appointment.ics"))
      assert ics
      assert ics.data =~ "SUMMARY:Συνεδρία με Dr Smith"
    end
  end

  describe "deliver_appointment_accepted/5 cancellation rule (D-12)" do
    @rule %{key: nil, full_hours: 48, half_hours: 12}

    test "a paid session's email states the booking's rule, in English" do
      {:ok, email} =
        UserNotifier.deliver_appointment_accepted(appointment(), "Dr Smith", "https://x", "en",
          cancellation_rule: @rule
        )

      for body <- [email.text_body, email.html_body] do
        assert body =~ "if you cancel 48 hours or more before the session"
        assert body =~ "between 12 and 48 hours before, half"
      end
    end

    test "and in Greek" do
      {:ok, email} =
        UserNotifier.deliver_appointment_accepted(appointment(), "Dr Smith", "https://x", "el",
          cancellation_rule: @rule
        )

      for body <- [email.text_body, email.html_body] do
        assert body =~ "αν ακυρώσετε 48 ώρες ή περισσότερο"
        assert body =~ "μεταξύ 12 και 48 ωρών πριν"
      end
    end

    test "without a rule nothing is said about refunds" do
      {:ok, email} =
        UserNotifier.deliver_appointment_accepted(appointment(), "Dr Smith", "https://x", "en")

      refute email.text_body =~ "Cancelling:"
      refute email.html_body =~ "Cancelling:"
    end
  end

  describe "deliver_appointment_requested/4" do
    test "localizes subject to Greek" do
      {:ok, email} =
        UserNotifier.deliver_appointment_requested(appointment(), "Maria", "https://x", "el")

      assert email.subject == "Νέο αίτημα ραντεβού στο Mehungry"
      assert email.html_body =~ "ζήτησε ραντεβού"
    end
  end
end
