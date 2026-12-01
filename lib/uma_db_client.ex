defmodule UmaDbClient do
  @moduledoc """
  Elixir gRPC client for UmaDB's DCB (Dynamic Consistency Boundary) service.

  ## Usage

      {:ok, channel} = UmaDbClient.connect("localhost:50051")

      # Append events
      event = UmaDbClient.Builder.event(type: "OrderPlaced", tags: ["order:1"], data: Jason.encode!(%{id: 1}))
      {:ok, position} = UmaDbClient.append(channel, [event])

      # Read events as a lazy stream
      {:ok, stream} = UmaDbClient.read(channel)
      Enum.each(stream, fn %UmaDb.V1.SequencedEvent{position: pos, event: e} ->
        IO.inspect({pos, e.event_type})
      end)

  ## TLS

  Pass gRPC credentials via `opts` to `connect/2`:

      cred = GRPC.Credential.new(ssl: [cacertfile: "/path/to/ca.pem"])
      {:ok, channel} = UmaDbClient.connect("myserver:443", cred: cred)

  ## Encoding and decoding payloads

  Event `data` is raw bytes, so callers normally encode and decode by hand. To
  configure that once, `use` this module to generate a client facade:

      defmodule MyApp.DB do
        use UmaDbClient, encode: &Jason.encode!/1, decode: &Jason.decode!/1
      end

      {:ok, channel} = MyApp.DB.connect("localhost:50051")

      event = MyApp.DB.event(type: "OrderPlaced", tags: ["order:1"], data: %{id: 1})
      {:ok, position} = MyApp.DB.append(channel, [event])

      {:ok, stream} = MyApp.DB.read(channel)
      Enum.each(stream, fn %UmaDbClient.Event{data: data} -> IO.inspect(data) end)

  See `__using__/1` for the full list of generated functions.
  """

  require Logger

  alias UmaDb.V1.DCB.Stub
  alias UmaDb.V1

  @type channel :: GRPC.Channel.t()
  @type position :: non_neg_integer()

  @typedoc "What `get_server_info/1` reports."
  @type server_info :: %{version: String.t(), protocol_version: non_neg_integer()}

  @typedoc """
  Why `append/3` failed. See `append/3`'s "Errors" section.
  """
  @type append_error ::
          {:append_condition_failed, %{position: position()}}
          | {:tracking_not_increasing,
             %{source: String.t(), position: position(), current: position()}}
          | {:failed_precondition, String.t() | nil}
          | GRPC.RPCError.t()
          | term()

  @doc """
  Generates a client facade with payload encoding and decoding configured.

  ## Options

  - `:encode` — applied to `event/1`'s `:data` before it is sent
  - `:decode` — applied to each event's `data` when read

  Both are optional and independent. Each accepts a one-argument function, a
  `{module, function}` tuple, or a module — exporting `encode!/1` for `:encode`
  and `decode!/1` for `:decode`, so `encode: Jason, decode: Jason` works.

  ## Generated functions

  - `event/1` — like `UmaDbClient.Builder.event/1`, but `:data` is a term run
    through `:encode`. Pass `:raw_data` instead to supply already-encoded bytes;
    passing both raises `ArgumentError`.
  - `read/2` and `subscribe/2` — return a lazy stream of `UmaDbClient.Event`
    structs with `data` decoded via `:decode`.
  - `connect/2`, `append/3`, `head/1`, `get_tracking_info/2`,
    `get_server_info/1` — delegate to this
    module.
  - `query/1`, `query_item/2`, `append_condition/1`, `tracking_info/2` —
    delegate to `UmaDbClient.Builder`.
  """
  defmacro __using__(opts) do
    encode = Keyword.get(opts, :encode)
    decode = Keyword.get(opts, :decode)

    quote do
      @doc """
      Builds an `UmaDb.V1.Event`, encoding `:data` with the configured encoder.
      """
      @spec event(keyword()) :: UmaDb.V1.Event.t()
      def event(opts) when is_list(opts) do
        opts
        |> UmaDbClient.Builder.__encode_opts__(unquote(encode))
        |> UmaDbClient.Builder.event()
      end

      @doc """
      Reads events, returning a lazy stream of decoded `UmaDbClient.Event` structs.
      """
      @spec read(UmaDbClient.channel(), keyword()) :: {:ok, Enumerable.t()} | {:error, term()}
      def read(channel, opts \\ []) do
        UmaDbClient.__decode_stream__(UmaDbClient.read(channel, opts), unquote(decode))
      end

      @doc """
      Subscribes to events, returning a lazy stream of decoded `UmaDbClient.Event` structs.
      """
      @spec subscribe(UmaDbClient.channel(), keyword()) ::
              {:ok, Enumerable.t()} | {:error, term()}
      def subscribe(channel, opts \\ []) do
        UmaDbClient.__decode_stream__(UmaDbClient.subscribe(channel, opts), unquote(decode))
      end

      defdelegate connect(target, opts \\ []), to: UmaDbClient
      defdelegate append(channel, events, opts \\ []), to: UmaDbClient
      defdelegate head(channel), to: UmaDbClient
      defdelegate get_tracking_info(channel, source), to: UmaDbClient
      defdelegate get_server_info(channel), to: UmaDbClient

      defdelegate query(items), to: UmaDbClient.Builder
      defdelegate query_item(types \\ [], tags \\ []), to: UmaDbClient.Builder
      defdelegate append_condition(opts \\ []), to: UmaDbClient.Builder
      defdelegate tracking_info(source, position), to: UmaDbClient.Builder
    end
  end

  @doc false
  def __decode_stream__({:ok, stream}, decode) do
    {:ok, Stream.map(stream, &UmaDbClient.Event.from_sequenced(&1, decode))}
  end

  def __decode_stream__({:error, _} = err, _decode), do: err

  @doc """
  Opens a gRPC channel to a UmaDB server.

  `target` is a `"host:port"` string. `opts` are passed directly to
  `GRPC.Stub.connect/2` (e.g. `cred:` for TLS, `interceptors:` etc.).
  """
  @spec connect(String.t(), keyword()) :: {:ok, channel()} | {:error, term()}
  def connect(target, opts \\ []) do
    GRPC.Stub.connect(target, opts)
  end

  @doc """
  Returns the current head position of the event log.

  Returns `{:ok, nil}` when the log is empty.
  """
  @spec head(channel()) :: {:ok, position() | nil} | {:error, term()}
  def head(channel) do
    case Stub.head(channel, %V1.HeadRequest{}) do
      {:ok, %V1.HeadResponse{position: pos}} -> {:ok, pos}
      {:error, _} = err -> err
    end
  end

  @doc """
  Returns the last tracked position for the given source identifier.

  Returns `{:ok, nil}` when no tracking record exists for `source`.
  """
  @spec get_tracking_info(channel(), String.t()) :: {:ok, position() | nil} | {:error, term()}
  def get_tracking_info(channel, source) do
    case Stub.get_tracking_info(channel, %V1.TrackingRequest{source: source}) do
      {:ok, %V1.TrackingResponse{position: pos}} -> {:ok, pos}
      {:error, _} = err -> err
    end
  end

  @doc """
  Returns the server's version and gRPC protocol version.

  `protocol_version` increases only when UmaDB's gRPC API changes: `1` is the
  0.7.x API, `2` (UmaDB 0.8.1) adds `ReadRequest.after` and this RPC.

  Servers older than 0.8.1 do not implement the RPC and give
  `{:error, :not_implemented}`; treat that as protocol version 1.

  The answer is cached per channel after the first successful or
  `:not_implemented` reply, so later calls cost nothing. Other errors (the
  server unreachable, say) are returned and not cached.
  """
  @spec get_server_info(channel()) :: {:ok, server_info()} | {:error, :not_implemented | term()}
  def get_server_info(channel) do
    key = server_info_key(channel)

    case key && :persistent_term.get(key, nil) do
      nil ->
        result = fetch_server_info(channel)
        if key && cacheable?(result), do: :persistent_term.put(key, result)
        result

      cached ->
        cached
    end
  end

  defp fetch_server_info(channel) do
    case Stub.get_server_info(channel, %V1.ServerInfoRequest{}) do
      {:ok, %V1.ServerInfoResponse{version: version, protocol_version: protocol_version}} ->
        {:ok, %{version: version, protocol_version: protocol_version}}

      {:error, %GRPC.RPCError{status: 12}} ->
        {:error, :not_implemented}

      {:error, _} = err ->
        err
    end
  end

  defp server_info_key(%{ref: ref}) when is_reference(ref), do: {__MODULE__, :server_info, ref}
  defp server_info_key(_channel), do: nil

  defp cacheable?({:ok, _}), do: true
  defp cacheable?({:error, :not_implemented}), do: true
  defp cacheable?(_), do: false

  @doc """
  Appends one or more events to the log.

  Returns `{:ok, position}` where `position` is the log position after the append.

  ## Options

  - `:condition` — an `UmaDb.V1.AppendCondition` struct for optimistic concurrency
  - `:tracking_info` — an `UmaDb.V1.TrackingInfo` struct to update a tracking cursor

  ## Errors

  The server refuses an append with gRPC status 9 (`FAILED_PRECONDITION`) for
  two different reasons. `append/3` tells them apart:

  - `{:error, {:append_condition_failed, %{position: position}}}` — the
    `:condition` matched an event, at `position`. Usually a concurrent writer:
    re-read, decide again, and retry.
  - `{:error, {:tracking_not_increasing, %{source: source, position: position, current: current}}}`
    — the `:tracking_info` position was not strictly greater than the cursor's
    `current` value. Retrying changes nothing: the cursor is already at or past
    `position`, usually because this work was already done. Neither the events
    nor the cursor were written.
  - `{:error, {:failed_precondition, message}}` — any other status-9 refusal,
    with the server's message, for wording this client does not recognize.

  Every other failure is returned unchanged, typically as a `GRPC.RPCError`.

  The two refusals are recognized by parsing the server's message. The tracking
  source is taken verbatim from it, so sources containing quotes, spaces or
  newlines are reported correctly.
  """
  @spec append(channel(), [V1.Event.t()], keyword()) ::
          {:ok, position()} | {:error, append_error()}
  def append(channel, events, opts \\ []) do
    request = %V1.AppendRequest{
      events: events,
      condition: Keyword.get(opts, :condition),
      tracking_info: Keyword.get(opts, :tracking_info)
    }

    case Stub.append(channel, request) do
      {:ok, %V1.AppendResponse{position: pos}} -> {:ok, pos}
      {:error, reason} -> {:error, __append_error__(reason)}
    end
  end

  @condition_failed ~r/\Aintegrity error: condition failed: matching event at position (\d+)\z/
  @tracking_not_increasing ~r/\Aintegrity error: condition failed: non-increasing tracking position for source '(.*)': (\d+) <= (\d+)\z/s

  @doc false
  @spec __append_error__(term()) :: append_error()
  def __append_error__(%GRPC.RPCError{status: 9, message: message}) when is_binary(message) do
    cond do
      match = Regex.run(@condition_failed, message, capture: :all_but_first) ->
        [position] = match
        {:append_condition_failed, %{position: String.to_integer(position)}}

      match = Regex.run(@tracking_not_increasing, message, capture: :all_but_first) ->
        [source, position, current] = match

        {:tracking_not_increasing,
         %{
           source: source,
           position: String.to_integer(position),
           current: String.to_integer(current)
         }}

      true ->
        {:failed_precondition, message}
    end
  end

  def __append_error__(%GRPC.RPCError{status: 9, message: message}),
    do: {:failed_precondition, message}

  def __append_error__(reason), do: reason

  @doc """
  Returns a lazy `Enumerable` of `UmaDb.V1.SequencedEvent` structs from the log.

  The stream is server-driven: each element is received from the server as it is
  produced. Iterate with `Enum.to_list/1`, `Stream.each/2`, etc.

  Mid-stream gRPC errors raise `GRPC.RPCError`. Wrap iteration in `try/rescue`
  if you need to recover from them.

  ## Options

  - `:query` — `UmaDb.V1.Query` to filter by event type and/or tags
  - `:backwards` — if `true`, read in reverse order
  - `:after` — read only events after this position (exclusive), in the
    direction of travel: positions greater than it, or less than it when
    `:backwards` is `true`. Works with every server version; see below.
  - `:limit` — maximum number of events to return
  - `:batch_size` — number of events per server response batch
  - `:subscribe` — if `true`, keep the stream open for new events after catching up
  - `:start` — **deprecated**, use `:after`. Starting position (inclusive).
    Still sent as the proto's `start` field and still honored by the server;
    logs a deprecation warning once per VM.

  Passing both `:after` and `:start` raises `ArgumentError`.

  `:after` is exclusive where `:start` was inclusive. Moving from one to the
  other means `after: n - 1` for `start: n` reading forwards, and
  `after: n + 1` reading backwards. Reading on from the last position you
  have seen is simply `after: last_seen`.

  ## Older servers

  Servers before UmaDB 0.8.0 do not know `ReadRequest.after` and would
  silently ignore it. So when `:after` is given, `read/2` first checks the
  server with `get_server_info/1` (once per channel, then cached). It sends
  `after` only to a server reporting protocol version 2 or later; otherwise it
  sends the equivalent inclusive `start` (`after + 1` forwards, `after - 1`
  backwards), which every server understands. If the check fails outright, the
  `start` form is used and the check is retried on the next read.
  """
  @spec read(channel(), keyword()) :: {:ok, Enumerable.t()} | {:error, term()}
  def read(channel, opts \\ []) do
    after_supported? = Keyword.get(opts, :after) == nil or after_supported?(channel)

    case Stub.read(channel, __read_request__(opts, after_supported?)) do
      {:ok, grpc_stream} ->
        {:ok, flatten_sequenced_events(grpc_stream, V1.ReadResponse)}

      {:error, _} = err ->
        err
    end
  end

  @doc """
  Returns a lazy `Enumerable` of `UmaDb.V1.SequencedEvent` structs, starting
  from the given position and continuing indefinitely as new events arrive.

  This is a long-running server-push stream. Blocking iteration (e.g. via
  `Enum.each/2`) will not return until the server closes the stream or an
  error occurs. Consider running it in a dedicated process.

  ## Options

  - `:query` — `UmaDb.V1.Query` to filter by event type and/or tags
  - `:after` — only receive events after this position
  - `:batch_size` — number of events per server response batch
  """
  @spec subscribe(channel(), keyword()) :: {:ok, Enumerable.t()} | {:error, term()}
  def subscribe(channel, opts \\ []) do
    request = %V1.SubscribeRequest{
      query: Keyword.get(opts, :query),
      after: Keyword.get(opts, :after),
      batch_size: Keyword.get(opts, :batch_size)
    }

    case Stub.subscribe(channel, request) do
      {:ok, grpc_stream} ->
        {:ok, flatten_sequenced_events(grpc_stream, V1.SubscribeResponse)}

      {:error, _} = err ->
        err
    end
  end

  @doc false
  @spec __read_request__(keyword()) :: V1.ReadRequest.t()
  def __read_request__(opts, after_supported? \\ true) do
    if Keyword.has_key?(opts, :after) and Keyword.has_key?(opts, :start) do
      raise ArgumentError,
            "UmaDbClient.read/2 accepts :after or the deprecated :start, not both"
    end

    if Keyword.has_key?(opts, :start), do: warn_start_deprecated()

    backwards = Keyword.get(opts, :backwards)

    {start, after_pos} =
      case Keyword.get(opts, :after) do
        nil -> {Keyword.get(opts, :start), nil}
        after_pos when after_supported? -> {nil, after_pos}
        after_pos -> {after_to_start(after_pos, backwards), nil}
      end

    %V1.ReadRequest{
      query: Keyword.get(opts, :query),
      start: start,
      after: after_pos,
      backwards: backwards,
      limit: Keyword.get(opts, :limit),
      subscribe: Keyword.get(opts, :subscribe),
      batch_size: Keyword.get(opts, :batch_size)
    }
  end

  defp after_to_start(after_pos, true), do: max(after_pos - 1, 0)
  defp after_to_start(after_pos, _forwards), do: after_pos + 1

  defp after_supported?(channel) do
    case get_server_info(channel) do
      {:ok, %{protocol_version: version}} -> version >= 2
      _ -> false
    end
  end

  @start_warned_key {__MODULE__, :start_deprecation_warned}

  defp warn_start_deprecated do
    unless :persistent_term.get(@start_warned_key, false) do
      :persistent_term.put(@start_warned_key, true)

      Logger.warning(
        "UmaDbClient.read/2's :start option is deprecated; use :after (exclusive). " <>
          "Reading forwards, start: n is after: n - 1."
      )
    end
  end

  defp flatten_sequenced_events(grpc_stream, response_module) do
    Stream.flat_map(grpc_stream, fn
      {:ok, response} ->
        Map.fetch!(response, :events)

      {:error, reason} ->
        raise GRPC.RPCError,
          status: GRPC.Status.internal(),
          message: "stream error from #{inspect(response_module)}: #{inspect(reason)}"
    end)
  end
end
