defmodule Kora.Messaging.Emojis do
  @moduledoc """
  The emojis offered to react with (D012), in the skin tone of the reader (D037).

  A curated list rather than any string: a reaction is shown to everyone, and
  a short list reads faster than the whole Unicode catalogue. The keyboard of
  the phone still offers every emoji inside a message.

  **Skin tones (D037).** The emojis of people and hands that accept a
  Fitzpatrick modifier — Unicode's `Emoji_Modifier_Base` property — are shown
  in the reader's tone: `"medium"` (🏽), `"medium_dark"` (🏾), `"dark"` (🏿) or
  `"none"` (the default yellow). The member chooses it in their settings
  (`users.skin_tone`); without a choice, the instance's
  (`KORA_DEFAULT_SKIN_TONE`, unset: yellow — Patrimoware sees no change;
  Baraza: `medium_dark`). Only a modifier base takes the tone: ❤️ or 🔥 stay as
  they are. A reaction keeps the tone it was given with: 👍🏾 and 👍 are two
  different reactions.
  """

  use Gettext, backend: KoraWeb.Gettext

  # Group titles are translated where they are shown (D033).
  @quick ~w(👍 ❤️ 😂 🙏 🎉)

  @groups [
    {gettext_noop("Réactions"), ~w(👍 👎 ❤️ 😂 😮 😢 😡 🙏 👏 🎉 🔥 💯)},
    {gettext_noop("Humeur"), ~w(😀 😊 😉 😅 🤔 😎 🥳 😬 🙈 🤝 💪 👀)},
    {gettext_noop("Au quotidien"), ~w(🏠 🏡 🏢 🔑 📈 📉 💶 🧾 📄 📅 🛠️ ✅)},
    {gettext_noop("Autour"), ~w(🇩🇪 🇫🇷 🌍 ☀️ 🌧️ ☕ 🍾 ⭐ 💡 ❓ ❗ 🚀)}
  ]

  @all @groups |> Enum.flat_map(&elem(&1, 1)) |> Enum.concat(@quick) |> Enum.uniq()

  # Les teints proposés (D037), du plus clair au plus foncé ; « none » : le jaune.
  @tones %{"none" => nil, "medium" => 0x1F3FD, "medium_dark" => 0x1F3FE, "dark" => 0x1F3FF}
  @tone_order ~w(none medium medium_dark dark)

  # Les cinq modificateurs de Fitzpatrick, 🏻 à 🏿.
  @modifiers 0x1F3FB..0x1F3FF

  # Unicode `Emoji_Modifier_Base` (emoji-data.txt) : les personnes et les mains
  # qui prennent un teint. 1F46A (famille), 1F46F et 1F93C (groupes) n'en sont
  # pas.
  @modifier_bases [
    0x261D..0x261D,
    0x26F9..0x26F9,
    0x270A..0x270D,
    0x1F385..0x1F385,
    0x1F3C2..0x1F3C4,
    0x1F3C7..0x1F3C7,
    0x1F3CA..0x1F3CC,
    0x1F442..0x1F443,
    0x1F446..0x1F450,
    0x1F466..0x1F469,
    0x1F46B..0x1F46E,
    0x1F470..0x1F478,
    0x1F47C..0x1F47C,
    0x1F481..0x1F483,
    0x1F485..0x1F487,
    0x1F48F..0x1F48F,
    0x1F491..0x1F491,
    0x1F4AA..0x1F4AA,
    0x1F574..0x1F575,
    0x1F57A..0x1F57A,
    0x1F590..0x1F590,
    0x1F595..0x1F596,
    0x1F645..0x1F647,
    0x1F64B..0x1F64F,
    0x1F6A3..0x1F6A3,
    0x1F6B4..0x1F6B6,
    0x1F6C0..0x1F6C0,
    0x1F6CC..0x1F6CC,
    0x1F90C..0x1F90C,
    0x1F90F..0x1F90F,
    0x1F918..0x1F91F,
    0x1F926..0x1F926,
    0x1F930..0x1F939,
    0x1F93D..0x1F93E,
    0x1F977..0x1F977,
    0x1F9B5..0x1F9B6,
    0x1F9B8..0x1F9B9,
    0x1F9BB..0x1F9BB,
    0x1F9CD..0x1F9CF,
    0x1F9D1..0x1F9DD,
    0x1FAC3..0x1FAC5,
    0x1FAF0..0x1FAF8
  ]

  @variation_selector 0xFE0F

  @doc "The quick reactions of the menu « ⋯ », in the given tone."
  def quick(tone \\ "none"), do: Enum.map(@quick, &with_tone(&1, tone))

  @doc "The groups of the picker, in the given tone."
  def groups(tone \\ "none"),
    do:
      Enum.map(@groups, fn {titre, emojis} -> {titre, Enum.map(emojis, &with_tone(&1, tone))} end)

  @doc """
  An emoji one may react with: one of the list, or one of its people and hands
  with any of the five skin tones (D037).
  """
  def allowed?(emoji) when is_binary(emoji), do: emoji in @all or allowed_with_tone?(emoji)
  def allowed?(_), do: false

  defp allowed_with_tone?(emoji) do
    case String.to_charlist(emoji) do
      [base, modifier | rest] when modifier in @modifiers ->
        modifier_base?(base) and
          (List.to_string([base | rest]) in @all or
             List.to_string([base, @variation_selector | rest]) in @all)

      _ ->
        false
    end
  end

  @doc "The tones a member may choose, in the order they are offered."
  def tones, do: @tone_order

  @doc """
  The tone of the instance (`:default_skin_tone`, D037): unset or unknown,
  `"none"` — the yellow every system shows.
  """
  def default_tone do
    tone = Application.get_env(:kora, :default_skin_tone)
    if Map.has_key?(@tones, tone), do: tone, else: "none"
  end

  @doc """
  Does the instance offer the choice of a tone (D037)? Only when it sets
  `KORA_DEFAULT_SKIN_TONE`: Patrimoware, which does not, sees no new setting.
  """
  def tone_choice?, do: Map.has_key?(@tones, Application.get_env(:kora, :default_skin_tone))

  @doc "The tone of a member: their choice, or the instance's."
  def tone_for(%{skin_tone: tone}) when is_binary(tone) do
    if Map.has_key?(@tones, tone), do: tone, else: default_tone()
  end

  def tone_for(_), do: default_tone()

  @doc """
  The emoji in this tone, if it is a person or a hand that takes one (Unicode
  `Emoji_Modifier_Base`); any other emoji, unchanged. A tone already there is
  replaced; `"none"` takes it away.
  """
  def with_tone(emoji, tone) when is_binary(emoji) do
    case String.to_charlist(emoji) do
      [base | rest] ->
        if modifier_base?(base), do: toned(base, rest, @tones[tone]), else: emoji

      [] ->
        emoji
    end
  end

  # Le jaune : seulement retirer un teint déjà là, le reste ne bouge pas.
  defp toned(base, [modifier | rest], nil) when modifier in @modifiers,
    do: List.to_string([base | rest])

  defp toned(base, rest, nil), do: List.to_string([base | rest])
  defp toned(base, rest, modifier), do: List.to_string([base, modifier | strip(rest)])

  # Le modificateur prend la place du sélecteur de variante (☝️ → ☝🏾) et d'un
  # teint déjà là.
  defp strip([@variation_selector | rest]), do: rest
  defp strip([modifier | rest]) when modifier in @modifiers, do: rest
  defp strip(rest), do: rest

  @doc "Does this code point take a skin tone (Unicode `Emoji_Modifier_Base`)?"
  def modifier_base?(codepoint) when is_integer(codepoint),
    do: Enum.any?(@modifier_bases, &(codepoint in &1))
end
