defmodule UmaDbClient.Builder do
  @moduledoc """
  Convenience constructors for UmaDB proto message structs.

  These are thin wrappers around the generated `UmaDb.V1.*` structs. You can
  always build structs directly if you prefer.

  `event/1` takes `:data` as raw bytes, so callers encode themselves:

      Builder.event(type: "OrderPlaced", data: Jason.encode!(%{id: 1}))

  To configure encoding and decoding once, see `use UmaDbClient`.
  """

  alias UmaDb.V1

  @event_opts [:type, :tags, :data, :metadata, :uuid]

  @doc false
  def __encode_opts__(opts, encode) do
    case {Keyword.has_key?(opts, :data), Keyword.has_key?(opts, :raw_data)} do
      {true, true} ->
        raise ArgumentError,
              "cannot pass both :data and :raw_data to event/1 — " <>
                ":data is run through the encoder, :raw_data is used as-is"

      {false, true} ->
        {raw, rest} = Keyword.pop(opts, :raw_data)
        Keyword.put(rest, :data, raw)

      {true, false} ->
        Keyword.update!(opts, :data, &encode(encode, &1))

      {false, false} ->
        opts
    end
  end

  defp encode(nil, term), do: term
  defp encode(fun, term) when is_function(fun, 1), do: fun.(term)

  defp encode({mod, fun}, term) when is_atom(mod) and is_atom(fun),
    do: apply(mod, fun, [term])

  defp encode(mod, term) when is_atom(mod), do: mod.encode!(term)

  @doc """
  Builds an `UmaDb.V1.Event` struct from a keyword list.

  ## Options

  - `:type` — (**required**) the event type, e.g. `"OrderPlaced"`
  - `:tags` — list of tag strings. Defaults to `[]`.
  - `:data` — the serialized payload, a binary. Defaults to `""`.
  - `:metadata` — a map or keyword list of `{key, value}` string pairs, each
    converted into an `UmaDb.V1.MetadataEntry`. Defaults to `[]`.
  - `:uuid` — identifier that enables idempotent conditional appends. Must be a
    valid UUID string; the server rejects anything else with a deserialization
    error. Defaults to `""` (no identifier).

  Raises `ArgumentError` if `:type` is missing or if unknown options are given.

  ## Examples

      iex> event = UmaDbClient.Builder.event(type: "OrderPlaced", tags: ["order:1"])
      iex> event.event_type
      "OrderPlaced"
      iex> event.tags
      ["order:1"]

      iex> event = UmaDbClient.Builder.event(type: "Foo", metadata: %{"user" => "alice"})
      iex> event.metadata
      [%UmaDb.V1.MetadataEntry{key: "user", value: "alice"}]

  """
  @spec event(keyword()) :: V1.Event.t()
  def event(opts) when is_list(opts) do
    validate_event_opts!(opts)

    %V1.Event{
      event_type: fetch_type!(opts),
      tags: Keyword.get(opts, :tags, []),
      data: Keyword.get(opts, :data, ""),
      uuid: Keyword.get(opts, :uuid, ""),
      metadata:
        opts
        |> Keyword.get(:metadata, [])
        |> Enum.map(fn {k, v} -> %V1.MetadataEntry{key: k, value: v} end)
    }
  end

  defp validate_event_opts!(opts) do
    case Keyword.keys(opts) -- @event_opts do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "unknown option(s) #{inspect(unknown)} for UmaDbClient.Builder.event/1, " <>
                "expected one of #{inspect(@event_opts)}"
    end
  end

  defp fetch_type!(opts) do
    case Keyword.fetch(opts, :type) do
      {:ok, type} -> type
      :error -> raise ArgumentError, ":type is required by UmaDbClient.Builder.event/1"
    end
  end

  @doc "Builds a `UmaDb.V1.Query` from a list of `UmaDb.V1.QueryItem` structs."
  @spec query([V1.QueryItem.t()]) :: V1.Query.t()
  def query(items) when is_list(items) do
    %V1.Query{items: items}
  end

  @doc "Builds a `UmaDb.V1.QueryItem` that matches events by type and/or tag."
  @spec query_item([String.t()], [String.t()]) :: V1.QueryItem.t()
  def query_item(types \\ [], tags \\ []) do
    %V1.QueryItem{types: types, tags: tags}
  end

  @doc """
  Builds an `UmaDb.V1.AppendCondition` for optimistic concurrency.

  ## Options

  - `:fail_if_events_match` — `UmaDb.V1.Query`; the append fails if any matching event exists
  - `:after` — only consider events after this position when evaluating the condition
  """
  @spec append_condition(keyword()) :: V1.AppendCondition.t()
  def append_condition(opts \\ []) do
    %V1.AppendCondition{
      fail_if_events_match: Keyword.get(opts, :fail_if_events_match),
      after: Keyword.get(opts, :after)
    }
  end

  @doc "Builds an `UmaDb.V1.TrackingInfo` to advance a named tracking cursor on append."
  @spec tracking_info(String.t(), non_neg_integer()) :: V1.TrackingInfo.t()
  def tracking_info(source, position) do
    %V1.TrackingInfo{source: source, position: position}
  end
end
