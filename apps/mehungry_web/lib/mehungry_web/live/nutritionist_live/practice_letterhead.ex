defmodule MehungryWeb.NutritionistLive.PracticeLetterhead do
  @moduledoc """
  The practice half of a printed letterhead — the practice logo when one is
  uploaded, then the practitioner's name, specialization, registration and
  contact lines — shared by the printable
  client record (`ClientRecord`) and the printable meal plan (`PlanPrint`).
  """
  use MehungryWeb, :html

  attr(:profile, :any, required: true)
  attr(:fallback_name, :string, default: nil)

  def practice(assigns) do
    ~H"""
    <div :if={@profile} class="text-sm">
      <%!-- Fixed height: the space is reserved before the image loads. White
           tile so a dark logo on a transparent PNG shows in the dark theme
           (print forces it transparent). A missing object removes the box. --%>
      <div :if={present?(@profile.logo_url)} class="letterhead-logo h-12 mb-2">
        <img
          src={@profile.logo_url}
          alt=""
          loading="eager"
          decoding="sync"
          class="h-full w-auto max-w-[12rem] object-contain object-left bg-white rounded p-0.5"
          onerror="this.parentElement.remove()"
        />
      </div>
      <p class="text-parchment font-semibold">{@profile.display_name || @fallback_name}</p>
      <p :if={present?(@profile.specialization)} class="text-parchment-dim">
        {@profile.specialization}
      </p>
      <p :if={present?(@profile.registration_number)} class="text-parchment-dim">
        {registration_line(@profile)}
      </p>
      <p :for={line <- practice_contact(@profile)} class="text-parchment-dim">{line}</p>
    </div>
    """
  end

  defp present?(val), do: is_binary(val) and String.trim(val) != ""

  # "Registered with ΠΣΔΔ · 1234" — as the practitioner entered it.
  defp registration_line(profile) do
    case profile.registration_body do
      body when is_binary(body) and body != "" ->
        gettext("Registered with %{body} · %{number}",
          body: body,
          number: profile.registration_number
        )

      _ ->
        gettext("Registration no. %{number}", number: profile.registration_number)
    end
  end

  defp practice_contact(profile) do
    Enum.filter([profile.office_address, profile.phone, profile.contact_email], &present?/1)
  end
end
