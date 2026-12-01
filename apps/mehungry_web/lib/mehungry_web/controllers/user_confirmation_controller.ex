defmodule MehungryWeb.UserConfirmationController do
  use MehungryWeb, :controller

  alias Mehungry.Accounts

  def new(conn, _params) do
    render(conn, "new.html")
  end

  def create(conn, %{"user" => %{"email" => email}}) do
    if user = Accounts.get_user_by_email(email) do
      Accounts.deliver_user_confirmation_instructions(
        user,
        &Routes.user_confirmation_url(conn, :edit, &1)
      )
    end

    conn
    |> put_flash(
      :info,
      "If your email is in our system and it has not been confirmed yet, " <>
        "you will receive an email with instructions shortly."
    )
    |> redirect(to: "/")
  end

  def edit(conn, %{"token" => token}) do
    render(conn, "edit.html", token: token)
  end

  # Do not log in the user after confirmation to avoid a
  # leaked token giving the user access to the account.
  def update(conn, %{"token" => token}) do
    case Accounts.confirm_user(token) do
      {:ok, user} ->
        # Straight to the login form: `/` would drop a logged-out user on the
        # anonymous landing page and leave them to find "Sign in" themselves.
        conn
        |> put_flash(:info, confirmed_message(user))
        |> redirect(to: Routes.user_session_path(conn, :new))

      :error ->
        # If there is a current user and the account was already confirmed,
        # then odds are that the confirmation link was already visited, either
        # by some automation or by the user themselves, so we redirect without
        # a warning message.
        case conn.assigns do
          %{current_user: %{confirmed_at: confirmed_at}} when not is_nil(confirmed_at) ->
            redirect(conn, to: "/")

          %{} ->
            conn
            |> put_flash(
              :error,
              "User confirmation link is invalid or it has expired. Log in to get a new one."
            )
            |> redirect(to: Routes.user_session_path(conn, :new))
        end
    end
  end

  defp confirmed_message(%{signup_plan: "pro"}) do
    days = Mehungry.Subscriptions.nutritionist_trial_length_days()
    "Your email is confirmed. Log in to start your #{days}-day free trial."
  end

  defp confirmed_message(_user), do: "Your email is confirmed. Log in to continue."
end
