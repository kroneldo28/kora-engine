defmodule Kora.Uploads do
  @moduledoc """
  Image files on disk, under `:uploads_dir` (a mounted volume in production).

  A file is kept only if its first bytes match the image type its extension
  announces: a page renamed `photo.png` is refused, not stored.
  """
  alias Kora.Messaging.Attachment

  @max_bytes 10_000_000

  def max_bytes, do: @max_bytes

  def dir, do: Application.fetch_env!(:kora, :uploads_dir)

  def path(storage_key), do: Path.join(dir(), storage_key)

  @doc "Moves an uploaded temp file into storage. Returns the attachment attributes."
  def store(tmp_path, filename) do
    with {:ok, content_type} <- Attachment.content_type_for(filename),
         :ok <- check_magic(tmp_path, content_type),
         %File.Stat{size: size} when size <= @max_bytes <- File.stat!(tmp_path) do
      ext = filename |> Path.extname() |> String.downcase()
      now = Date.utc_today()
      key = "#{now.year}/#{pad(now.month)}/#{Ecto.UUID.generate()}#{ext}"
      dest = path(key)
      File.mkdir_p!(Path.dirname(dest))
      File.cp!(tmp_path, dest)

      {:ok,
       %{
         storage_key: key,
         filename: filename |> Path.basename() |> String.slice(0, 200),
         content_type: content_type,
         byte_size: size
       }}
    else
      _ -> {:error, :not_an_image}
    end
  end

  defp check_magic(path, content_type) do
    head = File.open!(path, [:read, :binary], &IO.binread(&1, 12))

    if magic_matches?(head, content_type), do: :ok, else: :error
  end

  defp magic_matches?(<<0xFF, 0xD8, 0xFF, _::binary>>, "image/jpeg"), do: true
  defp magic_matches?(<<0x89, "PNG", _::binary>>, "image/png"), do: true
  defp magic_matches?(<<"GIF8", _::binary>>, "image/gif"), do: true
  defp magic_matches?(<<"RIFF", _::binary-size(4), "WEBP">>, "image/webp"), do: true
  defp magic_matches?(_, _), do: false

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  @doc "Stores bytes already in memory (a fetched avatar) under `key_prefix`, if they are an image."
  def store_bytes(bytes, key_prefix) when is_binary(bytes) do
    with {:ok, content_type, ext} <- sniff(bytes),
         true <- byte_size(bytes) <= 2_000_000 do
      key = "#{key_prefix}#{ext}"
      dest = path(key)
      File.mkdir_p!(Path.dirname(dest))
      File.write!(dest, bytes)
      {:ok, key, content_type}
    else
      _ -> {:error, :not_an_image}
    end
  end

  def delete(nil), do: :ok

  def delete(key) do
    _ = File.rm(path(key))
    :ok
  end

  defp sniff(<<0xFF, 0xD8, 0xFF, _::binary>>), do: {:ok, "image/jpeg", ".jpg"}
  defp sniff(<<0x89, "PNG", _::binary>>), do: {:ok, "image/png", ".png"}
  defp sniff(<<"RIFF", _::binary-size(4), "WEBP", _::binary>>), do: {:ok, "image/webp", ".webp"}
  defp sniff(_), do: :error

  def content_type_of(key) do
    case key |> Path.extname() |> String.downcase() do
      ".png" -> "image/png"
      ".webp" -> "image/webp"
      _ -> "image/jpeg"
    end
  end
end
