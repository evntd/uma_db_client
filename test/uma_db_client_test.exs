defmodule UmaDbClientTest do
  use ExUnit.Case, async: true

  alias UmaDbClient.Builder
  alias UmaDb.V1

  describe "Builder.event/3" do
    test "builds Event with all fields" do
      ev = Builder.event("OrderPlaced", ["order:1"], <<1, 2, 3>>)
      assert %V1.Event{event_type: "OrderPlaced", tags: ["order:1"], data: <<1, 2, 3>>} = ev
    end

    test "defaults tags and data" do
      ev = Builder.event("Foo")
      assert ev.tags == []
      assert ev.data == <<>>
      assert ev.metadata == []
    end

    test "builds metadata entries from key/value pairs" do
      ev = Builder.event("Foo", [], <<>>, %{"correlation_id" => "abc"})
      assert [%V1.MetadataEntry{key: "correlation_id", value: "abc"}] = ev.metadata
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
      ev = Builder.event("Foo", ["a", "b"], "hello")
      encoded = V1.Event.encode(ev)
      assert is_binary(encoded)
      decoded = V1.Event.decode(encoded)
      assert decoded.event_type == "Foo"
      assert decoded.tags == ["a", "b"]
      assert decoded.data == "hello"
    end

    test "Event with metadata encodes and decodes" do
      ev = Builder.event("Foo", [], "hello", [{"user", "alice"}, {"trace", "xyz"}])
      decoded = ev |> V1.Event.encode() |> V1.Event.decode()

      assert decoded.metadata == [
               %V1.MetadataEntry{key: "user", value: "alice"},
               %V1.MetadataEntry{key: "trace", value: "xyz"}
             ]
    end

    test "AppendRequest with nested messages encodes and decodes" do
      ev = Builder.event("Bar", [], <<255>>)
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

    test "HeadRequest encodes and decodes (empty message)" do
      req = %V1.HeadRequest{}
      assert V1.HeadRequest.decode(V1.HeadRequest.encode(req)) == req
    end
  end

  # Integration tests require a running UmaDB server.
  # Run with: UMADB_TARGET=localhost:50051 mix test --include integration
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
      ev = Builder.event("TestEvent", ["test:integration"], "payload")
      assert {:ok, pos} = UmaDbClient.append(channel, [ev])
      assert is_integer(pos)
    end

    test "read/2 returns a stream of SequencedEvent", %{channel: channel} do
      ev = Builder.event("ReadTestEvent", [], "data")
      {:ok, _} = UmaDbClient.append(channel, [ev])

      q = Builder.query([Builder.query_item(["ReadTestEvent"], [])])
      {:ok, stream} = UmaDbClient.read(channel, query: q)

      events = Enum.to_list(stream)
      assert Enum.any?(events, &(&1.event.event_type == "ReadTestEvent"))
    end

    test "get_tracking_info/2 returns nil for unknown source", %{channel: channel} do
      assert {:ok, nil} = UmaDbClient.get_tracking_info(channel, "nonexistent-source")
    end
  end
end
