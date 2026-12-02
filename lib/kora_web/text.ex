defmodule KoraWeb.Text do
  @moduledoc """
  Plain text made readable: web addresses become links, and a few marks
  written as in any chat become formatting (D030) — `**gras**`, `*italique*`
  or `_italique_`, `~~barré~~`, `` `code` ``, and a line starting with « - »
  becomes a bullet.

  The text is never interpreted as HTML — HEEx escapes every part — and only
  http(s) addresses become links, so a `javascript:` URL stays text.
  """

  @url ~r{https?://[^\s<>"]+}i
  # Punctuation that ends a sentence rather than the address.
  @trailing ~r{[.,;:!?)\]]+$}

  @spec split_links(String.t()) :: [{:text, String.t()} | {:link, String.t()}]
  def split_links(text) when is_binary(text) do
    @url
    |> Regex.split(text, include_captures: true)
    |> Enum.flat_map(&classify/1)
    |> Enum.reject(&match?({:text, ""}, &1))
    |> merge_text()
  end

  defp merge_text([{:text, a}, {:text, b} | rest]), do: merge_text([{:text, a <> b} | rest])
  defp merge_text([part | rest]), do: [part | merge_text(rest)]
  defp merge_text([]), do: []

  defp classify(part) do
    if Regex.match?(~r{\Ahttps?://}i, part) do
      case Regex.run(@trailing, part) do
        [tail] -> [{:link, String.replace_suffix(part, tail, "")}, {:text, tail}]
        nil -> [{:link, part}]
      end
    else
      [{:text, part}]
    end
  end

  @doc """
  Splits text on the « @Nom » of the members a message mentions (D027).

  Only the names the server recorded as mentions are highlighted: a stray
  « @ » in a sentence stays text. Longest names first, as when they were found.
  """
  @spec split_mentions(String.t(), [String.t()]) :: [{:text, String.t()} | {:mention, String.t()}]
  def split_mentions(text, []) when is_binary(text), do: [{:text, text}]

  def split_mentions(text, names) when is_binary(text) do
    alternatives =
      names
      |> Enum.uniq()
      |> Enum.sort_by(&String.length/1, :desc)
      |> Enum.map_join("|", &Regex.escape/1)

    ~r/(?<![\p{L}\p{N}])@(?:#{alternatives})(?![\p{L}\p{N}])/u
    |> Regex.split(text, include_captures: true)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(fn part ->
      if String.starts_with?(part, "@") and String.slice(part, 1..-1//1) in names,
        do: {:mention, String.slice(part, 1..-1//1)},
        else: {:text, part}
    end)
  end

  # One pattern per mark, tried left to right. A mark opens and closes on a
  # non-space, never across a line, and `*` or `_` inside a word stays text:
  # « 2*3*4 » or an address with « a_b_c » is not italic.
  @format ~r/\*\*(?=\S)(.+?)(?<=\S)\*\*|~~(?=\S)(.+?)(?<=\S)~~|`([^`\n]+)`|(?<![\p{L}\p{N}*])\*(?=[^\s*])([^*\n]+?)(?<=\S)\*(?![\p{L}\p{N}*])|(?<![\p{L}\p{N}_])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![\p{L}\p{N}_])/u
  @styles [:gras, :barre, :code, :italique, :italique]

  @doc """
  Splits text on its formatting marks (D030). The marks go, the words stay;
  nothing nests — formatting a chat message is not writing a document.
  """
  @spec split_format(String.t()) :: [{:text | :gras | :italique | :barre | :code, String.t()}]
  def split_format(text) when is_binary(text) do
    {parts, fin} =
      @format
      |> Regex.scan(text, return: :index)
      |> Enum.reduce({[], 0}, fn [{debut, longueur} | groupes], {acc, pos} ->
        {style, {g, gl}} =
          @styles |> Enum.zip(groupes) |> Enum.find(fn {_, {g, _}} -> g >= 0 end)

        acc = [
          {style, binary_part(text, g, gl)},
          {:text, binary_part(text, pos, debut - pos)} | acc
        ]

        {acc, debut + longueur}
      end)

    [{:text, binary_part(text, fin, byte_size(text) - fin)} | parts]
    |> Enum.reverse()
    |> Enum.reject(&(&1 == {:text, ""}))
  end

  @doc "A line written « - quelque chose » shows as a bullet (D030)."
  @spec puces(String.t()) :: String.t()
  def puces(text) when is_binary(text), do: Regex.replace(~r/^[-*] (?=\S)/m, text, "• ")

  @doc "The words without their marks, for a one-line excerpt (D030)."
  @spec sans_marques(String.t()) :: String.t()
  def sans_marques(text) when is_binary(text),
    do: text |> puces() |> split_format() |> Enum.map_join(&elem(&1, 1))
end
