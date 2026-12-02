defmodule UmaDbClientTest do
  use ExUnit.Case, async: true

  alias UmaDbClient.Builder
  alias UmaDb.V1

  doctest UmaDbClient.Builder

  describe "Builder.event/1" do
    test "builds Event with all fields" do
      ev =
        Builder.event(
          type: "OrderPlaced",
          tags: ["order:1"],
          data: <<1, 2, 3>>,
          uuid: "550e8400-e29b-41d4-a716-446655440000"
        )

      assert %V1.Event{
               event_type: "OrderPlaced",
               tags: ["order:1"],
               data: <<1, 2, 3>>,
               uuid: "550e8400-e29b-41d4-a716-446655440000"
             } = ev
    end

    test "defaults tags, data, metadata and uuid" do
      ev = Builder.event(type: "Foo")
      assert ev.event_type == "Foo"
      assert ev.tags == []
      assert ev.data == ""
      assert ev.metadata == []
      assert ev.uuid == ""
    end

    test "defaults match the underlying struct defaults" do
      ev = Builder.event(type: "Foo")
      assert ev == %V1.Event{event_type: "Foo"}
    end

    test "builds metadata entries from a map" do
      ev = Builder.event(type: "Foo", metadata: %{"correlation_id" => "abc"})
      assert [%V1.MetadataEntry{key: "correlation_id", value: "abc"}] = ev.metadata
    end

    test "builds metadata entries from a keyword-style list of pairs" do
      ev = Builder.event(type: "Foo", metadata: [{"user", "alice"}, {"trace", "xyz"}])

      assert [
               %V1.MetadataEntry{key: "user", value: "alice"},
               %V1.MetadataEntry{key: "trace", value: "xyz"}
             ] = ev.metadata
    end

    test "raises when :type is missing" do
      assert_raise ArgumentError, ~r/:type is required/, fn ->
        Builder.event(tags: ["a"])
      end

      assert_raise ArgumentError, ~r/:type is required/, fn ->
        Builder.event([])
      end
    end

    test "raises on unknown options" do
      assert_raise ArgumentError, ~r/unknown option\(s\) \[:id\]/, fn ->
        Builder.event(type: "Foo", id: "abc")
      end

      assert_raise ArgumentError, ~r/unknown option\(s\)/, fn ->
        Builder.event(typ: "Foo")
      end
    end
  end

  describe "use UmaDbClient, encode:/decode:" do
    defmodule FunDB do
      use UmaDbClient, encode: &Jason.encode!/1, decode: &Jason.decode!/1
    end

    defmodule TupleDB do
      use UmaDbClient, encode: {Jason, :encode!}, decode: {Jason, :decode!}
    end

    defmodule ModuleDB do
      use UmaDbClient, encode: Jason, decode: Jason
    end

    defmodule EncodeOnlyDB do
      use UmaDbClient, encode: &Jason.encode!/1
    end

    defmodule PlainDB do
      use UmaDbClient
    end

    # Builds the SequencedEvent shape the server would hand back.
    defp sequenced(event, position \\ 1) do
      %V1.SequencedEvent{position: position, event: event}
    end

    test "encodes :data with a function capture" do
      ev = FunDB.event(type: "OrderPlaced", tags: ["order:1"], data: %{id: 1})
      assert ev.event_type == "OrderPlaced"
      assert ev.tags == ["order:1"]
      assert Jason.decode!(ev.data) == %{"id" => 1}
    end

    test "encodes :data with a {module, function} tuple" do
      ev = TupleDB.event(type: "Foo", data: %{a: 1})
      assert Jason.decode!(ev.data) == %{"a" => 1}
    end

    test "encodes :data with a module exporting encode!/1" do
      ev = ModuleDB.event(type: "Foo", data: %{a: 1})
      assert Jason.decode!(ev.data) == %{"a" => 1}
    end

    test ":raw_data bypasses the encoder" do
      ev = FunDB.event(type: "Snapshot", raw_data: <<1, 2, 3>>)
      assert ev.data == <<1, 2, 3>>
    end

    test "without :encode, :data must already be bytes" do
      ev = PlainDB.event(type: "Foo", data: "raw")
      assert ev.data == "raw"
    end

    test "omitting data still defaults to empty binary" do
      ev = FunDB.event(type: "Foo")
      assert ev == %V1.Event{event_type: "Foo"}
    end

    test "raises when both :data and :raw_data are given" do
      assert_raise ArgumentError, ~r/cannot pass both :data and :raw_data/, fn ->
        FunDB.event(type: "Foo", data: %{a: 1}, raw_data: <<1>>)
      end
    end

    test "still validates required :type and unknown options" do
      assert_raise ArgumentError, ~r/:type is required/, fn ->
        FunDB.event(data: %{a: 1})
      end

      assert_raise ArgumentError, ~r/unknown option\(s\)/, fn ->
        FunDB.event(type: "Foo", nope: 1)
      end
    end

    test "decodes data into an UmaDbClient.Event" do
      raw = FunDB.event(type: "OrderPlaced", tags: ["order:1"], data: %{id: 1})
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw, 7)]}, &Jason.decode!/1)

      assert [
               %UmaDbClient.Event{
                 position: 7,
                 type: "OrderPlaced",
                 tags: ["order:1"],
                 data: %{"id" => 1}
               }
             ] = Enum.to_list(stream)
    end

    test "an empty payload decodes to nil rather than raising" do
      raw = FunDB.event(type: "NoPayload")
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw)]}, &Jason.decode!/1)

      assert [%UmaDbClient.Event{data: nil, type: "NoPayload"}] = Enum.to_list(stream)
    end

    test "without :decode the data stays raw" do
      raw = EncodeOnlyDB.event(type: "Foo", data: %{a: 1})
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw)]}, nil)

      assert [%UmaDbClient.Event{data: "{\"a\":1}"}] = Enum.to_list(stream)
    end

    test "metadata becomes a map and an empty uuid becomes nil" do
      raw = FunDB.event(type: "Foo", data: %{a: 1}, metadata: %{"user" => "alice"})
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw)]}, &Jason.decode!/1)

      assert [%UmaDbClient.Event{metadata: %{"user" => "alice"}, uuid: nil}] =
               Enum.to_list(stream)
    end

    test "tracking info becomes a map with atom keys" do
      raw = FunDB.event(type: "Foo", data: %{a: 1})

      sequenced = %V1.SequencedEvent{
        position: 3,
        event: raw,
        tracking_info: %V1.TrackingInfo{source: "projection:orders", position: 7}
      }

      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced]}, &Jason.decode!/1)

      assert [%UmaDbClient.Event{tracking_info: %{source: "projection:orders", position: 7}}] =
               Enum.to_list(stream)
    end

    test "absent tracking info is nil" do
      raw = FunDB.event(type: "Foo", data: %{a: 1})
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw)]}, &Jason.decode!/1)

      assert [%UmaDbClient.Event{tracking_info: nil}] = Enum.to_list(stream)
    end

    test "a set uuid is preserved" do
      uuid = "550e8400-e29b-41d4-a716-446655440000"
      raw = FunDB.event(type: "Foo", data: %{a: 1}, uuid: uuid)
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw)]}, &Jason.decode!/1)

      assert [%UmaDbClient.Event{uuid: ^uuid}] = Enum.to_list(stream)
    end

    test "decoding preserves laziness" do
      raw = FunDB.event(type: "Foo", data: %{a: 1})
      {:ok, stream} = UmaDbClient.__decode_stream__({:ok, [sequenced(raw)]}, &Jason.decode!/1)

      refute is_list(stream)
      assert length(Enum.to_list(stream)) == 1
    end

    test "read/subscribe errors pass through undecoded" do
      assert {:error, :nope} = UmaDbClient.__decode_stream__({:error, :nope}, &Jason.decode!/1)
    end

    test "delegates the builder functions" do
      assert FunDB.query_item(["T"], ["tag"]) == Builder.query_item(["T"], ["tag"])
      assert FunDB.query([]) == Builder.query([])
      assert FunDB.tracking_info("s", 1) == Builder.tracking_info("s", 1)
      assert FunDB.append_condition() == Builder.append_condition()
    end

    test "exports the delegated client functions" do
      for {fun, arity} <- [connect: 2, append: 3, head: 1, get_tracking_info: 2, read: 2] do
        assert function_exported?(FunDB, fun, arity),
               "expected FunDB.#{fun}/#{arity} to be generated"
      end
    end
  end

  describe "Builder.query_item/2" do
    test "builds QueryItem" do
      qi = Builder.query_item(["OrderPlaced"], ["order:1"])
      assert qi.types == ["OrderPlaced"]
      assert qi.tags == ["order:1"]
    end

    test "defaults to empty lists" do
      qi = Builder.query_item()
      assert qi.types == []
      assert qi.tags == []
    end
  end

  describe "Builder.query/1" do
    test "wraps items in Query" do
      qi = Builder.query_item(["T"], [])
      q = Builder.query([qi])
      assert length(q.items) == 1
      assert hd(q.items).types == ["T"]
    end
  end

  describe "Builder.append_condition/1" do
    test "builds AppendCondition with query" do
      q = Builder.query([Builder.query_item(["X"], [])])
      cond_ = Builder.append_condition(fail_if_events_match: q)
      assert cond_.fail_if_events_match == q
      assert is_nil(cond_.after)
    end
  end

  describe "Builder.tracking_info/2" do
    test "builds TrackingInfo" do
      ti = Builder.tracking_info("my-service", 42)
      assert ti.source == "my-service"
      assert ti.position == 42
    end
  end

  describe "proto encoding round-trip" do
    test "Event encodes and decodes" do
      ev = Builder.event(type: "Foo", tags: ["a", "b"], data: "hello")
      encoded = V1.Event.encode(ev)
      assert is_binary(encoded)
      decoded = V1.Event.decode(encoded)
      assert decoded.event_type == "Foo"
      assert decoded.tags == ["a", "b"]
      assert decoded.data == "hello"
    end

    test "Event with metadata encodes and decodes" do
      ev =
        Builder.event(type: "Foo", data: "hello", metadata: [{"user", "alice"}, {"trace", "xyz"}])

      decoded = ev |> V1.Event.encode() |> V1.Event.decode()

      assert decoded.metadata == [
               %V1.MetadataEntry{key: "user", value: "alice"},
               %V1.MetadataEntry{key: "trace", value: "xyz"}
             ]
    end

    test "AppendRequest with nested messages encodes and decodes" do
      ev = Builder.event(type: "Bar", data: <<255>>)
      q = Builder.query([Builder.query_item(["Bar"], [])])
      cond_ = Builder.append_condition(fail_if_events_match: q, after: 10)

      req = %V1.AppendRequest{events: [ev], condition: cond_}
      encoded = V1.AppendRequest.encode(req)
      decoded = V1.AppendRequest.decode(encoded)

      assert hd(decoded.events).event_type == "Bar"
      assert decoded.condition.after == 10
    end

    test "ReadRequest with all optional fields encodes and decodes" do
      q = Builder.query([Builder.query_item(["T"], ["tag:1"])])

      req = %V1.ReadRequest{
        query: q,
        start: 5,
        backwards: true,
        limit: 100,
        batch_size: 10
      }

      decoded = req |> V1.ReadRequest.encode() |> V1.ReadRequest.decode()
      assert decoded.start == 5
      assert decoded.backwards == true
      assert decoded.limit == 100
    end

    test "SequencedEvent round-trips tracking_info (added in umadb 0.7.0)" do
      sequenced = %V1.SequencedEvent{
        position: 5,
        event: Builder.event(type: "Foo", data: "d"),
        tracking_info: %V1.TrackingInfo{source: "projection:orders", position: 4}
      }

      decoded = sequenced |> V1.SequencedEvent.encode() |> V1.SequencedEvent.decode()

      assert decoded.position == 5
      assert decoded.tracking_info == %V1.TrackingInfo{source: "projection:orders", position: 4}
    end

    test "SequencedEvent without tracking_info decodes to nil" do
      sequenced = %V1.SequencedEvent{position: 1, event: Builder.event(type: "Foo")}
      decoded = sequenced |> V1.SequencedEvent.encode() |> V1.SequencedEvent.decode()

      assert decoded.tracking_info == nil
    end

    test "ErrorType includes CANCELLED_BY_SERVER (added in umadb-proto 0.7.17)" do
      assert V1.ErrorResponse.ErrorType.value(:CANCELLED_BY_SERVER) == 7
      assert V1.ErrorResponse.ErrorType.key(7) == :CANCELLED_BY_SERVER

      resp = %V1.ErrorResponse{message: "cancelled by server", error_type: :CANCELLED_BY_SERVER}
      assert V1.ErrorResponse.decode(V1.ErrorResponse.encode(resp)) == resp
    end

    test "ServerInfoResponse round-trips (added in umadb-proto 0.8.1)" do
      resp = %V1.ServerInfoResponse{version: "0.8.1", protocol_version: 2}
      assert V1.ServerInfoResponse.decode(V1.ServerInfoResponse.encode(resp)) == resp
    end

    test "HeadRequest encodes and decodes (empty message)" do
      req = %V1.HeadRequest{}
      assert V1.HeadRequest.decode(V1.HeadRequest.encode(req)) == req
    end
  end

  describe "read/2 request options" do
    import ExUnit.CaptureLog

    test ":after is sent as ReadRequest.after, leaving start unset" do
      req = UmaDbClient.__read_request__(after: 41, backwards: true, limit: 10)
      assert %V1.ReadRequest{after: 41, start: nil, backwards: true, limit: 10} = req
    end

    test "no position option leaves both fields unset" do
      assert %V1.ReadRequest{after: nil, start: nil} = UmaDbClient.__read_request__([])
    end

    test "ReadRequest.after round-trips as field 7" do
      req = %V1.ReadRequest{after: 41}
      assert V1.ReadRequest.decode(V1.ReadRequest.encode(req)) == req
      assert V1.ReadRequest.encode(req) == <<7 * 8, 41>>
    end

    test "deprecated :start is still sent, and warns once" do
      :persistent_term.erase({UmaDbClient, :start_deprecation_warned})

      log =
        capture_log(fn ->
          assert %V1.ReadRequest{start: 3, after: nil} = UmaDbClient.__read_request__(start: 3)
        end)

      assert log =~ ":start option is deprecated"

      assert capture_log(fn -> UmaDbClient.__read_request__(start: 3) end) == ""
    end

    test ":after falls back to an inclusive :start when the server lacks it" do
      assert %V1.ReadRequest{start: 6, after: nil} =
               UmaDbClient.__read_request__([after: 5], false)

      assert %V1.ReadRequest{start: 4, after: nil, backwards: true} =
               UmaDbClient.__read_request__([after: 5, backwards: true], false)

      assert %V1.ReadRequest{start: 0, after: nil} =
               UmaDbClient.__read_request__([after: 0, backwards: true], false)
    end

    test "the fallback leaves a deprecated :start alone" do
      assert %V1.ReadRequest{start: 3, after: nil} =
               UmaDbClient.__read_request__([start: 3], false)
    end

    test "passing both :after and :start raises" do
      assert_raise ArgumentError, ~r/:after or the deprecated :start, not both/, fn ->
        UmaDbClient.__read_request__(after: 1, start: 3)
      end
    end
  end

  describe "append/3 error normalization" do
    defp rpc_error(status, message), do: %GRPC.RPCError{status: status, message: message}

    test "a matched append condition becomes :append_condition_failed" do
      err = rpc_error(9, "integrity error: condition failed: matching event at position 13")

      assert UmaDbClient.__append_error__(err) ==
               {:append_condition_failed, %{position: 13}}
    end

    test "a non-increasing tracking position becomes :tracking_not_increasing" do
      err =
        rpc_error(
          9,
          "integrity error: condition failed: non-increasing tracking position " <>
            "for source 'track2_30722': 5 <= 5"
        )

      assert UmaDbClient.__append_error__(err) ==
               {:tracking_not_increasing, %{source: "track2_30722", position: 5, current: 5}}
    end

    test "a lower tracking position reports both positions" do
      err =
        rpc_error(
          9,
          "integrity error: condition failed: non-increasing tracking position " <>
            "for source 'orders': 4 <= 9"
        )

      assert UmaDbClient.__append_error__(err) ==
               {:tracking_not_increasing, %{source: "orders", position: 4, current: 9}}
    end

    for source <- [
          "it's a \"src\" with spaces",
          "x': 1 <= 2",
          "line\nbreak",
          "ünï",
          ""
        ] do
      test "the tracking source is taken verbatim: #{inspect(source)}" do
        source = unquote(source)

        err =
          rpc_error(
            9,
            "integrity error: condition failed: non-increasing tracking position " <>
              "for source '#{source}': 5 <= 5"
          )

        assert UmaDbClient.__append_error__(err) ==
                 {:tracking_not_increasing, %{source: source, position: 5, current: 5}}
      end
    end

    test "an unrecognized status-9 message becomes :failed_precondition" do
      message = "integrity error: condition failed: something new"

      assert UmaDbClient.__append_error__(rpc_error(9, message)) ==
               {:failed_precondition, message}
    end

    test "a status-9 message with trailing text is not misread" do
      message = "integrity error: condition failed: matching event at position 13 (and more)"

      assert UmaDbClient.__append_error__(rpc_error(9, message)) ==
               {:failed_precondition, message}
    end

    test "a status-9 error without a message becomes :failed_precondition" do
      assert UmaDbClient.__append_error__(rpc_error(9, nil)) == {:failed_precondition, nil}
    end

    test "any other status is returned unchanged" do
      err = rpc_error(14, "integrity error: condition failed: matching event at position 13")
      assert UmaDbClient.__append_error__(err) == err
    end

    test "a non-RPCError reason is returned unchanged" do
      assert UmaDbClient.__append_error__(:timeout) == :timeout
    end
  end

  # Integration tests require a running UmaDB server.
  # Run with: UMADB_TARGET=localhost:50051 mix test --include skip
  @moduletag :skip
  describe "live server" do
    setup do
      target = System.get_env("UMADB_TARGET", "localhost:50051")
      {:ok, channel} = UmaDbClient.connect(target)
      on_exit(fn -> GRPC.Stub.disconnect(channel) end)
      %{channel: channel}
    end

    test "head/1 returns position or nil", %{channel: channel} do
      assert {:ok, pos} = UmaDbClient.head(channel)
      assert is_integer(pos) or is_nil(pos)
    end

    test "append/2 returns new position", %{channel: channel} do
      ev = Builder.event(type: "TestEvent", tags: ["test:integration"], data: "payload")
      assert {:ok, pos} = UmaDbClient.append(channel, [ev])
      assert is_integer(pos)
    end

    test "read/2 returns a stream of SequencedEvent", %{channel: channel} do
      ev = Builder.event(type: "ReadTestEvent", data: "data")
      {:ok, _} = UmaDbClient.append(channel, [ev])

      q = Builder.query([Builder.query_item(["ReadTestEvent"], [])])
      {:ok, stream} = UmaDbClient.read(channel, query: q)

      events = Enum.to_list(stream)
      assert Enum.any?(events, &(&1.event.event_type == "ReadTestEvent"))
    end

    test "read/2 :after is exclusive in the direction of travel, on any server", %{
      channel: channel
    } do
      tag = "test:after:#{System.unique_integer([:positive])}"
      events = for i <- 1..5, do: Builder.event(type: "AfterTest#{i}", tags: [tag])
      {:ok, _} = UmaDbClient.append(channel, events)

      query = Builder.query([Builder.query_item([], [tag])])

      positions = fn opts ->
        {:ok, stream} = UmaDbClient.read(channel, [query: query] ++ opts)
        Enum.map(stream, & &1.position)
      end

      [p1, p2, p3, p4, p5] = positions.([])

      assert positions.(after: p2) == [p3, p4, p5]
      assert positions.(backwards: true, after: p4) == [p3, p2, p1]
      assert positions.(after: p2, limit: 2) == [p3, p4]
      assert positions.(after: p5) == []
      assert positions.(backwards: true, after: 0) == []
    end

    test "get_server_info/1 reports protocol version 2 or later (UmaDB 0.8.1+)", %{
      channel: channel
    } do
      assert {:ok, %{version: version, protocol_version: protocol}} =
               UmaDbClient.get_server_info(channel)

      assert is_binary(version) and protocol >= 2

      assert UmaDbClient.get_server_info(channel) ==
               {:ok, %{version: version, protocol_version: protocol}}
    end

    test "get_tracking_info/2 returns nil for unknown source", %{channel: channel} do
      assert {:ok, nil} = UmaDbClient.get_tracking_info(channel, "nonexistent-source")
    end

    test "append/3 with a stale :after gives :append_condition_failed", %{channel: channel} do
      tag = "test:stale:#{System.unique_integer([:positive])}"
      {:ok, pos} = UmaDbClient.append(channel, [Builder.event(type: "StaleTest", tags: [tag])])

      query = Builder.query([Builder.query_item([], [tag])])
      condition = Builder.append_condition(fail_if_events_match: query, after: pos - 1)

      assert UmaDbClient.append(channel, [Builder.event(type: "StaleTest", tags: [tag])],
               condition: condition
             ) == {:error, {:append_condition_failed, %{position: pos}}}
    end

    # UmaDB 0.8.1 and earlier exit on this request instead of answering it.
    test "an empty append/3 with a failing condition is refused (UmaDB 0.8.2+)", %{
      channel: channel
    } do
      tag = "test:empty:#{System.unique_integer([:positive])}"
      {:ok, pos} = UmaDbClient.append(channel, [Builder.event(type: "EmptyTest", tags: [tag])])

      query = Builder.query([Builder.query_item([], [tag])])
      condition = Builder.append_condition(fail_if_events_match: query, after: pos - 1)

      assert UmaDbClient.append(channel, [], condition: condition) ==
               {:error, {:append_condition_failed, %{position: pos}}}
    end

    test "append/3 refuses an equal or lower tracking position", %{channel: channel} do
      source = "test:tracking '#{System.unique_integer([:positive])}' with spaces"
      {:ok, _} = UmaDbClient.append(channel, [], tracking_info: Builder.tracking_info(source, 5))

      assert UmaDbClient.append(channel, [], tracking_info: Builder.tracking_info(source, 5)) ==
               {:error, {:tracking_not_increasing, %{source: source, position: 5, current: 5}}}

      assert UmaDbClient.append(channel, [], tracking_info: Builder.tracking_info(source, 4)) ==
               {:error, {:tracking_not_increasing, %{source: source, position: 4, current: 5}}}

      assert {:ok, _} =
               UmaDbClient.append(channel, [], tracking_info: Builder.tracking_info(source, 6))

      assert {:ok, 6} = UmaDbClient.get_tracking_info(channel, source)
    end
  end
end
