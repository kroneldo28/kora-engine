defmodule KoraWeb.TextFormatTest do
  @moduledoc "La mise en forme d'un message (D030)."
  use ExUnit.Case, async: true

  import KoraWeb.Text

  test "gras, italique, barré, code" do
    assert split_format("Un **point** et *un autre*, _encore_, ~~non~~ et `0,5 %`") == [
             {:text, "Un "},
             {:gras, "point"},
             {:text, " et "},
             {:italique, "un autre"},
             {:text, ", "},
             {:italique, "encore"},
             {:text, ", "},
             {:barre, "non"},
             {:text, " et "},
             {:code, "0,5 %"}
           ]
  end

  test "une étoile ou un tiret bas dans un mot reste du texte" do
    assert split_format("2*3*4 et https://x.de/a_b_c") == [{:text, "2*3*4 et https://x.de/a_b_c"}]
  end

  test "une marque ne s'ouvre pas sur une espace, ni d'une ligne à l'autre" do
    assert split_format("5 * 3 * 2") == [{:text, "5 * 3 * 2"}]
    assert split_format("**début\nfin**") == [{:text, "**début\nfin**"}]
  end

  test "le texte sans marque reste entier, accents compris" do
    assert split_format("Révision à l'été") == [{:text, "Révision à l'été"}]
    assert split_format("") == []
  end

  test "une ligne « - » devient une puce, un tiret dans la phrase reste" do
    assert puces("Voici :\n- un\n- deux\nRendez-vous - demain") ==
             "Voici :\n• un\n• deux\nRendez-vous - demain"
  end

  test "un extrait garde les mots, pas les marques" do
    assert sans_marques("**Bienvenue.** Lisez *ceci*") == "Bienvenue. Lisez ceci"
  end
end
