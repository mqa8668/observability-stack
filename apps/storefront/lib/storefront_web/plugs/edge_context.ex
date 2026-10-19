defmodule StorefrontWeb.Plugs.EdgeContext do
  @moduledoc """
  Copies what the edge knows about a request onto the server span and the log metadata:
  `X-Request-ID` (also the trace id) and the WAF verdict HAProxy adds (`X-Waf-Score`, `X-Waf-Rules`).

  HAProxy deletes client-supplied copies of these headers. Without HAProxy (lite profile) a client could send
  them, so every value is checked against a strict shape and dropped otherwise.
  """
  @behaviour Plug
  alias OpenTelemetry.Tracer
  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    request_id = header(conn, "x-request-id", ~r/\A[0-9a-f]{32}\z/)
    score = header(conn, "x-waf-score", ~r/\A\d{1,4}\z/)
    rules = header(conn, "x-waf-rules", ~r/\A\d{1,7}(,\d{1,7}){0,49}\z/)

    attrs =
      [
        {"request.id", request_id},
        {"waf.anomaly_score", score && String.to_integer(score)},
        {"waf.rule_ids", rules}
      ]
      |> Enum.reject(fn {_, v} -> is_nil(v) end)

    if attrs != [], do: Tracer.set_attributes(attrs)
    if request_id, do: Logger.metadata(request_id: request_id)
    conn
  end

  defp header(conn, name, shape) do
    case get_req_header(conn, name) do
      [value | _] -> if Regex.match?(shape, value), do: value
      _ -> nil
    end
  end
end
