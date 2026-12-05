defmodule MehungryWeb.UserRegistrationController do
  use MehungryWeb, :controller

  alias Mehungry.Accounts
  alias Mehungry.Accounts.User
  alias MehungryWeb.Plugs.CaptureAcquisition
  alias MehungryWeb.Turnstile

  def new(conn, params) do
    changeset = Accounts.change_user_registration(%User{})

    conn
    |> MehungryWeb.UserAuth.remember_return_to(params["return_to"])
    |> remember_plan(params)
    |> render_new(changeset)
  end

  # A visitor arriving from the landing page's "Start your practice" buttons
  # (`/register?plan=pro`) is a nutritionist: after they confirm and sign in,
  # send them straight to the Pro plan on the upgrade page instead of the
  # consumer home. `UserAuth.log_in_user/3` honors `:user_return_to` for every
  # sign-in path (password and OAuth). The session only covers a sign-in in
  # this same browser, so `register/2` also writes the plan onto the user
  # (`users.signup_plan`) for a confirmation email opened somewhere else.
  # `:signup_plan` drives that and the hint on the form.
  defp remember_plan(conn, %{"plan" => "pro"}) do
    locale = MehungryWeb.Locale.detect(conn)

    conn
    |> put_session(:signup_plan, "pro")
    |> put_session(:user_return_to, "/#{locale}/upgrade?plan=pro")
  end

  defp remember_plan(conn, _params), do: conn

  defp render_new(conn, changeset) do
    pro_intent = get_session(conn, :signup_plan) == "pro"

    render(conn, "new.html",
      changeset: changeset,
      turnstile_site_key: Turnstile.site_key(),
      pro_intent: pro_intent,
      pro_trial_days: Mehungry.Subscriptions.nutritionist_trial_length_days(),
      # The nutritionist path leads to a paid plan with a trial, so "free
      # account" would be the wrong promise in the tab title.
      page_title: if(pro_intent, do: "Start Your Practice", else: "Create Your Free Account")
    )
  end

  def create(conn, %{"user" => user_params} = params) do
    token = params["cf-turnstile-response"]

    case Turnstile.verify(token, client_ip(conn)) do
      :ok ->
        register(conn, user_params)

      {:error, _reason} ->
        # Re-render the form (preserving what was entered) instead of redirecting,
        # so the user sees why the submission didn't go through.
        changeset = Accounts.change_user_registration(%User{}, user_params)

        conn
        |> put_flash(:error, "Captcha verification failed. Please try again.")
        |> render_new(changeset)
    end
  end

  defp register(conn, user_params) do
    case Accounts.register_user(user_params) do
      {:ok, user} ->
        remember_plan_on_user(conn, user)

        # Send the confirmation email in the visitor's locale (our audience is
        # overwhelmingly Greek). A delivery failure must not crash the request
        # after the account already exists — but it must not be silently
        # swallowed either: if Mailgun rejects it, tell the user so they can
        # resend, rather than sending them to wait for an email that never comes.
        delivery =
          Accounts.deliver_user_confirmation_instructions(
            user,
            &Routes.user_confirmation_url(conn, :edit, &1),
            MehungryWeb.Locale.detect(conn)
          )

        conn
        |> CaptureAcquisition.record_signup(user, "email")
        |> put_flash(:ga_event, Jason.encode!(%{name: "sign_up", params: %{method: "email"}}))
        |> confirmation_flash(delivery)
        |> redirect(to: Routes.user_session_path(conn, :new))

      {:error, %Ecto.Changeset{} = changeset} ->
        render_new(conn, changeset)
    end
  end

  # Never blocks sign-up: a failed write only costs the cross-browser redirect.
  defp remember_plan_on_user(conn, user) do
    if get_session(conn, :signup_plan) == "pro", do: Accounts.set_signup_plan(user, "pro")
  end

  # Flash message depends on whether the confirmation email actually went out.
  # On failure we point the user at the login page, which resends the link on
  # the next sign-in attempt (and now shows a "resend" link).
  defp confirmation_flash(conn, {:ok, _email}) do
    put_flash(
      conn,
      :info,
      "Account created! Please check your email to confirm your account before logging in."
    )
  end

  defp confirmation_flash(conn, _error) do
    put_flash(
      conn,
      :error,
      "Account created, but we couldn't send the confirmation email just now. " <>
        "Try logging in to resend the confirmation link."
    )
  end

  # Behind the ALB, conn.remote_ip is the load balancer, so prefer the first hop
  # of x-forwarded-for (matches MehungryWeb.Presence's approach).
  defp client_ip(conn) do
    case Plug.Conn.get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] ->
        forwarded |> String.split(",") |> List.first() |> String.trim()

      [] ->
        conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end
