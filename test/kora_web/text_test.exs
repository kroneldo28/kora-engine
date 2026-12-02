defmodule KoraWeb.TextTest do
  use ExUnit.Case, async: true

  import KoraWeb.Text

  test "links web addresses, leaves the sentence's punctuation out" do
    assert split_links("Voir https://patrimoware.com/biens, merci.") == [
             {:text, "Voir "},
             {:link, "https://patrimoware.com/biens"},
             {:text, ", merci."}
           ]
  end

  test "never a javascript: link" do
    assert split_links("javascript:alert(1)") == [{:text, "javascript:alert(1)"}]
  end

  test "plain text stays whole" do
    assert split_links("Bonjour à tous") == [{:text, "Bonjour à tous"}]
  end
end
