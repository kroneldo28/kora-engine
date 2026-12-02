defmodule Kora.UploadsTest do
  use ExUnit.Case, async: true

  alias Kora.Uploads

  @tag :tmp_dir
  test "keeps a real image, refuses a page renamed as one", %{tmp_dir: dir} do
    png = Path.join(dir, "vrai.png")
    File.write!(png, Kora.Fixtures.png_bytes())

    assert {:ok, %{content_type: "image/png", filename: "Capture.PNG"}} =
             Uploads.store(png, "Capture.PNG")

    page = Path.join(dir, "faux.png")
    File.write!(page, "<html><script>alert(1)</script></html>")
    assert {:error, :not_an_image} = Uploads.store(page, "faux.png")

    svg = Path.join(dir, "dessin.svg")
    File.write!(svg, "<svg/>")
    assert {:error, :not_an_image} = Uploads.store(svg, "dessin.svg")
  end
end
