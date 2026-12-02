defmodule KoraWeb.TextMentionsTest do
  use ExUnit.Case, async: true

  alias KoraWeb.Text

  test "les noms mentionnés deviennent des mentions, le reste reste du texte" do
    assert Text.split_mentions("Merci @Paul et @Ana Maria !", ["Paul", "Ana Maria"]) == [
             {:text, "Merci "},
             {:mention, "Paul"},
             {:text, " et "},
             {:mention, "Ana Maria"},
             {:text, " !"}
           ]
  end

  test "un « @ » qui ne nomme personne reste du texte" do
    assert Text.split_mentions("écrire à contact@Paul.de", ["Paul"]) == [
             {:text, "écrire à contact@Paul.de"}
           ]

    assert Text.split_mentions("Bonjour @Paul", []) == [{:text, "Bonjour @Paul"}]
  end
end
