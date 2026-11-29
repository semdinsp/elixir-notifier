# Sends a real test notification to your phone.
#
#     export TELEGRAM_BOT_TOKEN="123456789:AA-your-bot-token-here"
#     export TELEGRAM_CHAT_ID="your-chat-id"
#     mix run scripts/send_test_message.exs [info|warning|critical]
#
# PUSHOVER_TOKEN / PUSHOVER_USER are optional. When set, :warning and
# :critical also go to Pushover (critical = emergency priority, which repeats
# until acknowledged). Exits non-zero if any channel fails or the route
# names an unknown channel.

defmodule Notifier.SendTestMessage do
  @env %{
    telegram_bot_token: "TELEGRAM_BOT_TOKEN",
    telegram_chat_id: "TELEGRAM_CHAT_ID",
    pushover_token: "PUSHOVER_TOKEN",
    pushover_user: "PUSHOVER_USER"
  }

  @levels %{"info" => :info, "warning" => :warning, "critical" => :critical}

  def run(argv) do
    level = parse_level(argv)

    missing =
      for var <- ["TELEGRAM_BOT_TOKEN", "TELEGRAM_CHAT_ID"], blank?(System.get_env(var)), do: var

    if missing != [] do
      abort("Missing environment variable(s): #{Enum.join(missing, ", ")}")
    end

    for {key, var} <- @env, value = System.get_env(var), not blank?(value) do
      Application.put_env(:notifier, key, value)
    end

    host = :inet.gethostname() |> elem(1) |> to_string()
    time = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    IO.puts("Sending #{level} test notification...")

    {:ok, results} =
      Notifier.notify(
        level,
        "Notifier test (#{level})",
        "If you can read this, Notifier is working.\nSent from #{host} at #{time}.",
        mode: :sync,
        url: "https://github.com/semdinsp/elixir-notifier"
      )

    for {channel, result} <- results do
      IO.puts("  #{channel}: #{if result == :ok, do: "ok", else: inspect(result)}")
    end

    skipped = skipped(level, results)

    for {channel, reason} <- skipped do
      IO.puts("  #{channel}: skipped (#{reason})")
    end

    cond do
      results == [] ->
        fail("No channels were configured for #{level}; nothing sent.")

      Enum.any?(skipped, fn {_, reason} -> reason == "unknown channel" end) ->
        fail("The #{level} route names an unknown channel; check config :notifier, :routes.")

      Enum.all?(results, fn {_, result} -> result == :ok end) ->
        IO.puts("Done. Check your phone.")
        stop(0)

      true ->
        fail("One or more channels failed (see above).")
    end
  end

  # notify/4 silently omits routed channels it didn't deliver to. Resolve the
  # route the same way it does (string names, duplicates) so a channel that
  # was sent is never reported as skipped.
  defp skipped(level, results) do
    sent = Enum.map(results, fn {channel, _} -> channel end)

    Notifier.routes()
    |> Map.get(level, [])
    |> Enum.map(fn name ->
      case Notifier.lookup_channel(name) do
        {:ok, key, _mod} -> {key, "not configured"}
        {:cancel, _} -> {label(name), "unknown channel"}
      end
    end)
    |> Enum.uniq()
    |> Enum.reject(fn {channel, _} -> channel in sent end)
  end

  # Route entries come from config and may not be printable (e.g. a tuple);
  # atoms and strings for the same name collapse to one label.
  defp label(name) when is_atom(name) or is_binary(name), do: to_string(name)
  defp label(name), do: inspect(name)

  defp parse_level([]), do: :info

  defp parse_level([arg | _]) do
    case Map.fetch(@levels, arg) do
      {:ok, level} -> level
      :error -> abort("Unknown level #{inspect(arg)}. Use info, warning or critical.")
    end
  end

  defp blank?(value), do: value in [nil, ""]

  defp fail(message) do
    IO.puts(:stderr, "error: " <> message)
    stop(1)
  end

  defp abort(message) do
    IO.puts(:stderr, "error: " <> message)

    IO.puts(:stderr, """

    Usage:
      export TELEGRAM_BOT_TOKEN="..."
      export TELEGRAM_CHAT_ID="..."
      mix run scripts/send_test_message.exs [info|warning|critical]
    """)

    stop(1)
  end

  # System.halt/1 exits immediately and can drop queued Logger output (e.g. the
  # "not configured; skipping" warnings). System.stop/1 shuts down cleanly but
  # is asynchronous, so block until the VM exits. If an application hangs
  # during shutdown, force the exit after 5 seconds so callers (cron, CI)
  # always get a status back.
  defp stop(status) do
    spawn(fn ->
      Process.sleep(5_000)
      System.halt(status)
    end)

    System.stop(status)
    Process.sleep(:infinity)
  end
end

Notifier.SendTestMessage.run(System.argv())
