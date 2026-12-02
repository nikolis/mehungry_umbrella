defmodule MehungryWeb.InstagramAccountPicker do
  @moduledoc """
  Chooser for which Instagram account to post to, when the connected Facebook
  user has more than one Page with a linked Instagram account
  (`Mehungry.Social.Instagram.linked_accounts/1`). Renders nothing for zero or
  one account — there is nothing to choose.

  Emits `"select_instagram_account"` with `%{"page_id" => id}` (to `target`
  when given); the handler calls
  `Mehungry.Social.Instagram.connect_from_facebook_pages/2`.
  """
  use Phoenix.Component

  attr :id, :string, required: true
  attr :accounts, :list, required: true
  attr :selected, :string, default: nil, doc: "Facebook Page id of the account in use"
  attr :target, :any, default: nil
  attr :label, :string, default: "Post to"

  def picker(assigns) do
    ~H"""
    <form
      :if={length(@accounts) > 1}
      id={@id}
      phx-change="select_instagram_account"
      phx-target={@target}
      class="flex items-center gap-2 mt-2"
    >
      <label for={@id <> "-select"} class="text-parchment-dim text-xs">{@label}</label>
      <select
        id={@id <> "-select"}
        name="page_id"
        class="bg-ink-panel2 border border-ink-panel2 text-parchment text-sm rounded-lg px-3 py-1.5 pr-8"
      >
        <option
          :for={account <- @accounts}
          value={account.page_id}
          selected={account.page_id == @selected}
        >
          {account_label(account)}
        </option>
      </select>
    </form>
    """
  end

  defp account_label(%{username: nil, page_name: page_name}), do: page_name

  defp account_label(%{username: username, page_name: page_name}),
    do: "@#{username} · #{page_name}"
end
