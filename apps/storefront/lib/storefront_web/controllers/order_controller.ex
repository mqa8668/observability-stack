defmodule StorefrontWeb.OrderController do
  use StorefrontWeb, :controller
  require Logger

  alias Storefront.Clients

  @max_gift_note 280

  def create(conn, %{"product_id" => pid, "quantity" => qty} = params)
      when is_integer(pid) and pid > 0 and is_integer(qty) and qty > 0 and qty <= 100 do
    case gift_note(params) do
      {:ok, note_length} ->
        place(conn, pid, qty, note_length)

      :error ->
        conn
        |> put_status(400)
        |> json(%{error: "gift_note must be text of at most 280 characters"})
    end
  end

  def create(conn, _params) do
    conn |> put_status(400) |> json(%{error: "product_id >= 1 and 1 <= quantity <= 100 required"})
  end

  # Optional free text for the WAF false positive walkthrough. Only its length is logged and it is never stored.
  defp gift_note(%{"gift_note" => note}) when is_binary(note) do
    if String.length(note) <= @max_gift_note, do: {:ok, String.length(note)}, else: :error
  end

  defp gift_note(%{"gift_note" => _}), do: :error
  defp gift_note(_), do: {:ok, nil}

  defp place(conn, pid, qty, note_length) do
    if note_length, do: Logger.info("order with gift note", gift_note_length: note_length)

    case Clients.reserve(pid, qty) do
      {:ok, _, order} ->
        conn |> put_status(201) |> json(%{order: order})

      {:error, {:status, 404, _}} ->
        conn |> put_status(404) |> json(%{error: "product not found"})

      {:error, {:status, 409, _}} ->
        conn |> put_status(409) |> json(%{error: "insufficient stock"})

      {:error, reason} ->
        Logger.error("reservation failed", error: inspect(reason))
        conn |> put_status(502) |> json(%{error: "catalog unavailable"})
    end
  end
end
