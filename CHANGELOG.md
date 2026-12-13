# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.8.7] - 2026-12-12

### Changed

- Track UmaDB 0.8.7. The proto changed in comments only and the protocol
  version is still 2, so there are no wire or public-API changes. Upstream
  0.8.7 polishes UmaDB's TypeScript and Python clients and moves off a yanked
  serde release; none of it affects this client.

## [0.8.6] - 2026-12-12

### Changed

- Track UmaDB 0.8.6. The proto changed in comments only and the protocol
  version is still 2, so there are no wire or public-API changes. Upstream
  0.8.6 fixes publishing of UmaDB's TypeScript client and does not affect
  this client.

## [0.8.5] - 2026-12-11

### Changed

- Track UmaDB 0.8.5. The proto changed in comments only and the protocol
  version is still 2, so there are no wire or public-API changes. There is no
  client 0.8.4: `umadb-proto` 0.8.4 was never published to crates.io, so this
  release goes straight from 0.8.3 to 0.8.5. Upstream 0.8.4 and 0.8.5 add a
  TypeScript client and restore musl Linux server builds; neither affects this
  client.

## [0.8.3] - 2026-12-03

### Changed

- Track UmaDB 0.8.3. The proto changed in comments only and the protocol
  version is still 2, so there are no wire or public-API changes. Upstream
  0.8.3 makes cancelling streams faster in UmaDB's Python client.

## [0.8.2] - 2026-12-01

### Changed

- Track UmaDB 0.8.2. The proto changed in comments only, so there are no wire
  or public-API changes.
- **Upgrade servers to UmaDB 0.8.2.** Up to 0.8.1, an `append/3` with no
  events and an append condition that fails makes the server process exit
  instead of answering (verified on 0.8.1; UmaDB is crash-safe, so nothing is
  lost, but the server goes down). An empty append with a condition is a
  normal pattern for advancing a tracking cursor. From 0.8.2 the server
  refuses it like any failed condition, which this client returns as
  `{:error, {:append_condition_failed, %{position: _}}}`.

## [0.8.1] - 2026-12-01

### Added

- `get_server_info/1` returns `{:ok, %{version: _, protocol_version: _}}`
  from UmaDB's new `GetServerInfo` RPC (`umadb-proto` 0.8.1). Servers older
  than 0.8.1 answer `{:error, :not_implemented}`, meaning protocol version 1.
  The answer is cached per channel. Also delegated by `use UmaDbClient`
  facades.

### Fixed

- `read/2`'s `:after` now works against servers older than UmaDB 0.8.0. In
  0.8.0 it was sent unconditionally, and an older server silently ignored it
  and read from the beginning. `read/2` now checks the server's protocol
  version once per channel and, below version 2, sends the equivalent
  inclusive `start` (`after + 1` forwards, `after - 1` backwards), matching
  UmaDB's Rust and Python clients. **Use 0.8.1 rather than 0.8.0.**

### Changed

- Track `umadb-proto` 0.8.1: the `GetServerInfo` RPC and its two messages, and
  comment-only changes elsewhere.

## [0.8.0] - 2026-11-30

### Added

- `read/2` accepts `:after`, an **exclusive** position in the direction of
  travel: forwards it reads positions greater than `after`, backwards positions
  less than it. Sent as the new `ReadRequest.after` field (field 7) from
  `umadb-proto` 0.8.0, aligning with UmaDB's Rust and Python clients.

  **Requires UmaDB 0.8.0 or later.** An older server silently ignores the
  field and reads from the beginning.

### Deprecated

- `read/2`'s `:start` (inclusive). It still works against every server version
  and logs a deprecation warning once per VM. Convert `start: n` to
  `after: n - 1` reading forwards, or `after: n + 1` reading backwards.
  Passing both raises `ArgumentError`.

### Changed

- Track `umadb-proto` 0.8.0. The only proto change is the new
  `ReadRequest.after` field; servers keep accepting `start`, so existing code
  keeps working unchanged.

## [0.7.19] - 2026-11-30

### Changed

- Track `umadb-proto` 0.7.19. The proto is byte-identical to 0.7.18, so there
  are no wire or public-API changes; this release only aligns the client
  version with the latest UmaDB. Upstream 0.7.19 changes are confined to
  UmaDB's Python package and its own Rust client.

## [0.7.18] - 2026-11-29

### Changed

- Track `umadb-proto` 0.7.18. The proto is byte-identical to 0.7.17, so there
  are no wire or public-API changes; this release only aligns the client
  version with the latest UmaDB. Upstream 0.7.18 changes are confined to
  UmaDB's Python package (module layout for IDE import completion).

## [0.7.17] - 2026-11-29

### Added

- `UmaDb.V1.ErrorResponse.ErrorType` gains `:CANCELLED_BY_SERVER` (value 7),
  tracking `umadb-proto` 0.7.17. No other proto changes.

### Changed

- Track UmaDB 0.7.17. A server that is shutting down now cancels active read
  and subscribe streams with an error instead of ending them quietly. Through
  this client that surfaces as a `GRPC.RPCError` raised while iterating, with
  status `13` and a message containing `cancelled by server`. Code that
  enumerates `read/2` or `subscribe/2` streams without rescuing will now crash
  on a server shutdown, where before a read silently came back truncated and a
  subscription silently ended. No client code changed.

## [0.7.16] - 2026-11-28

### Changed

- **Breaking:** `append/3` now tells its two status-9 (`FAILED_PRECONDITION`)
  refusals apart instead of returning a bare `GRPC.RPCError` for both. A matched
  append condition is retryable; a non-increasing tracking position is not,
  because the cursor is already at or past it. Callers matching
  `%GRPC.RPCError{status: 9}` from `append/3` must change:

  ```elixir
  # Before
  {:error, %GRPC.RPCError{status: 9, message: "integrity error: condition failed: matching event at position 13"}}
  {:error, %GRPC.RPCError{status: 9, message: "integrity error: condition failed: non-increasing tracking position for source 'orders': 5 <= 5"}}

  # After
  {:error, {:append_condition_failed, %{position: 13}}}
  {:error, {:tracking_not_increasing, %{source: "orders", position: 5, current: 5}}}
  ```

  A status-9 message the client does not recognize comes back as
  `{:error, {:failed_precondition, message}}`. Every other error, from
  `append/3` or any other function, is unchanged. The new shapes are typed as
  `t:UmaDbClient.append_error/0`.

- Track `umadb-proto` 0.7.16. The proto is byte-identical to 0.7.15 and unchanged
  since 0.7.0, so there are no wire changes. Upstream 0.7.16 changes are
  confined to server startup and shutdown.

### Fixed

- The integration tests can now run: `test/test_helper.exs` starts the
  `GRPC.Client.Supervisor` that grpc 0.11 requires, and the comment above them
  gives the working command, `mix test --include skip`.

## [0.7.15] - 2026-11-28

### Changed

- Track `umadb-proto` 0.7.15. The proto is byte-identical to 0.7.14 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB. Upstream 0.7.15 changes are
  confined to UmaDB's own Rust and Python clients.

## [0.7.14] - 2026-11-28

### Changed

- Track `umadb-proto` 0.7.14. The proto is byte-identical to 0.7.13 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB.

## [0.7.13] - 2026-11-27

### Changed

- Track `umadb-proto` 0.7.13. The proto is byte-identical to 0.7.8 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB.
- UmaDB 0.7.12 changed how the server computes `ReadResponse.head` when `start`,
  `limit` or `backwards` are used, so that it is always safe as an append
  condition's `after`. This client still discards `ReadResponse.head`, so the
  change has no effect here.

## [0.7.8] - 2026-09-21

### Changed

- Track `umadb-proto` 0.7.8. The proto is byte-identical to 0.7.7 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB.

## [0.7.7] - 2026-08-14

### Changed

- Track `umadb-proto` 0.7.7. The proto is byte-identical to 0.7.5 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB. No 0.7.6 client release was
  cut — UmaDB 0.7.6 and 0.7.7 shipped the same day with the same proto.

## [0.7.5] - 2026-08-10

### Changed

- Track `umadb-proto` 0.7.5. The proto is byte-identical to 0.7.4 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB.

## [0.7.4] - 2026-08-10

### Changed

- Track `umadb-proto` 0.7.4. The proto is byte-identical to 0.7.3 and unchanged
  since 0.7.0, so there are no wire or public-API changes; this release only
  aligns the client version with the latest UmaDB.

## [0.7.3] - 2026-08-05

### Added

- `use UmaDbClient, encode: &Jason.encode!/1, decode: &Jason.decode!/1` generates
  a client facade that encodes event payloads on the way in and decodes them on
  the way out, so payloads no longer need encoding at every call site. Both
  options are optional and independent, and each accepts a one-argument
  function, a `{module, function}` tuple, or a module exporting `encode!/1` /
  `decode!/1`. `:raw_data` bypasses the encoder for already-encoded values, and
  passing both `:data` and `:raw_data` raises `ArgumentError`. The facade also
  delegates `connect/2`, `append/3`, `head/1`, `get_tracking_info/2` and the
  `UmaDbClient.Builder` constructors.
- `UmaDbClient.Event` — the struct returned by facade reads and subscriptions,
  with the payload decoded, `metadata` as a plain map, and `uuid` as `nil` when
  absent. An event recorded without a payload reads back as `data: nil`.
  `UmaDbClient.read/2` and `UmaDbClient.subscribe/2` are unchanged and still
  return `UmaDb.V1.SequencedEvent` structs.
- `UmaDb.V1.SequencedEvent` gains an optional `tracking_info` field, added to the
  proto in umadb 0.7.0. Reads and subscriptions now return the tracking cursor
  that was recorded with the append. The change is additive and wire-compatible.
  `UmaDbClient.Event` exposes it as a `%{source: ..., position: ...}` map, or
  `nil` when the event was appended without one.

### Changed

- **BREAKING:** the positional four-argument `Builder.event` is replaced by
  `UmaDbClient.Builder.event/1`, which takes a keyword list. `:type` is required;
  `:tags`, `:data`, `:metadata` and the new `:uuid` are optional. Unknown options
  and a missing `:type` raise `ArgumentError`.

  ```elixir
  # before
  Builder.event("OrderPlaced", ["order:1"], data, %{"user" => "alice"})

  # after
  Builder.event(
    type: "OrderPlaced",
    tags: ["order:1"],
    data: data,
    metadata: %{"user" => "alice"}
  )
  ```

  The new `:uuid` option makes idempotent conditional appends reachable from the
  builder; previously it required constructing a `%UmaDb.V1.Event{}` by hand.

- Track `umadb-proto` 0.7.3, up from 0.6.4. The only schema change in that range
  is the `SequencedEvent.tracking_info` field noted above, introduced in 0.7.0;
  0.7.1 through 0.7.3 are byte-identical to it.

### Fixed

- ExDoc `main` pointed at `UmadbClient` instead of `UmaDbClient`, so the generated
  documentation's landing page redirected to a nonexistent module page.

### Documentation

- Rewrite the README around usage examples: connecting (including TLS), appending
  (idempotent retries and optimistic concurrency), reading and querying,
  subscribing, head and tracking positions, a data-type reference, error handling,
  and end-to-end examples. Also documents current limitations (no API-key auth,
  `read/2` does not surface the head position) and the fact that the streams
  returned by `read/2` and `subscribe/2` are single-use.
- Move the proto regeneration instructions out of the README and into `CLAUDE.md`,
  along with the `Umadb.V1` vs. `UmaDb.V1` module-naming caveat.

## [0.6.7] - 2026-07-24

### Changed

- Track `umadb-proto` 0.6.7. The proto surface (messages, fields, and the five
  `DCB` RPCs) is unchanged from 0.6.4, so there are no wire or public-API changes;
  this release only aligns the client version with the latest UmaDB.

## [0.6.4] - 2026-07-07

### Added

- Initial published release: gRPC client for UmaDB's DCB (Dynamic Consistency
  Boundary) event store, wrapping `UmaDb.V1.DCB.Stub` with `connect/2`, `head/1`,
  `get_tracking_info/2`, `append/3`, `read/2`, and `subscribe/2`, plus
  `UmaDbClient.Builder` convenience constructors.
- Build and publish GitHub Actions workflows.
- MIT license.

[0.8.7]: https://github.com/evntd/uma_db_client/compare/v0.8.6...v0.8.7
[0.8.6]: https://github.com/evntd/uma_db_client/compare/v0.8.5...v0.8.6
[0.8.5]: https://github.com/evntd/uma_db_client/compare/v0.8.3...v0.8.5
[0.8.3]: https://github.com/evntd/uma_db_client/compare/v0.8.2...v0.8.3
[0.8.2]: https://github.com/evntd/uma_db_client/compare/v0.8.1...v0.8.2
[0.8.1]: https://github.com/evntd/uma_db_client/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/evntd/uma_db_client/compare/v0.7.19...v0.8.0
[0.7.19]: https://github.com/evntd/uma_db_client/compare/v0.7.18...v0.7.19
[0.7.18]: https://github.com/evntd/uma_db_client/compare/v0.7.17...v0.7.18
[0.7.17]: https://github.com/evntd/uma_db_client/compare/v0.7.16...v0.7.17
[0.7.16]: https://github.com/evntd/uma_db_client/compare/v0.7.15...v0.7.16
[0.7.15]: https://github.com/evntd/uma_db_client/compare/v0.7.14...v0.7.15
[0.7.14]: https://github.com/evntd/uma_db_client/compare/v0.7.13...v0.7.14
[0.7.13]: https://github.com/evntd/uma_db_client/compare/v0.7.8...v0.7.13
[0.7.8]: https://github.com/evntd/uma_db_client/compare/v0.7.7...v0.7.8
[0.7.7]: https://github.com/evntd/uma_db_client/compare/v0.7.5...v0.7.7
[0.7.5]: https://github.com/evntd/uma_db_client/compare/v0.7.4...v0.7.5
[0.7.4]: https://github.com/evntd/uma_db_client/compare/v0.7.3...v0.7.4
[0.7.3]: https://github.com/evntd/uma_db_client/compare/v0.6.7...v0.7.3
[0.6.7]: https://github.com/evntd/uma_db_client/compare/v0.6.4...v0.6.7
[0.6.4]: https://github.com/evntd/uma_db_client/releases/tag/v0.6.4
