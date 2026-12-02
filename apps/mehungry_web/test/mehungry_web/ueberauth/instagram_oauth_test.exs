defmodule Ueberauth.Strategy.Instagram.OAuthTest do
  use ExUnit.Case, async: true

  alias Ueberauth.Strategy.Instagram.OAuth

  describe "normalize_token/1" do
    test "keeps a flat response as is" do
      token = OAuth2.AccessToken.new(%{"access_token" => "abc", "user_id" => 42})

      assert %{access_token: "abc", other_params: %{"user_id" => 42}} =
               OAuth.normalize_token(token)
    end

    test "unwraps the documented data-list response" do
      token =
        OAuth2.AccessToken.new(%{
          "data" => [%{"access_token" => "abc", "user_id" => "42", "permissions" => "a,b"}]
        })

      assert %{access_token: "abc", other_params: %{"user_id" => "42", "permissions" => "a,b"}} =
               OAuth.normalize_token(token)
    end

    test "decodes a body that arrived as an undecoded JSON string" do
      token = OAuth2.AccessToken.new(~s({"data":[{"access_token":"abc","user_id":"42"}]}))

      assert %{access_token: "abc", other_params: %{"user_id" => "42"}} =
               OAuth.normalize_token(token)
    end

    test "leaves an error response without an access token" do
      token =
        OAuth2.AccessToken.new(%{"error_type" => "OAuthException", "error_message" => "bad"})

      assert %{access_token: nil, other_params: %{"error_type" => "OAuthException"}} =
               OAuth.normalize_token(token)
    end
  end

  test "the client decodes JSON token responses" do
    assert %{serializers: %{"application/json" => Jason}} = OAuth.client()
  end
end
