# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
mix compile          # compile
mix test             # run all tests
mix test test/path/to/file_test.exs  # run a single test file
mix test test/path/to/file_test.exs:42  # run a single test by line number
mix format           # format code (lib/, test/, mix.exs)
mix format --check-formatted  # verify formatting without changing files
mix docs             # generate ExDoc documentation
```

## Architecture

`uma_db_client` is an Elixir Hex package (v0.8.7, requires Elixir ~> 1.18) — a gRPC client library for UmaDB's DCB service. Depends on `:grpc ~> 0.11` and `:protobuf ~> 0.16`. The package version mirrors the UmaDB / `umadb-proto` version it targets.

- `lib/uma_db_client.ex` — root `UmaDbClient` module; public API wrapping `UmaDb.V1.DCB.Stub`
- `lib/uma_db_client/builder.ex` — `UmaDbClient.Builder` convenience constructors
- `lib/uma_db/v1/uma_db.pb.ex` — hand-written generated proto file (`UmaDb.V1.*` messages + `UmaDb.V1.DCB.Stub`)
- `test/` — ExUnit tests; unit tests (no server) + integration tests tagged `:skip`

Elixir conventions in use: `@moduledoc`/`@doc` with embedded `iex>` doctest examples, formatter enforced via `.formatter.exs`.

## Regenerating `uma_db.pb.ex`

`lib/uma_db/v1/uma_db.pb.ex` is generated from the `umadb.proto` definition published in the [`umadb-proto`](https://crates.io/crates/umadb-proto) crate.

**Read this before regenerating.** The committed file is hand-maintained to use `UmaDb.V1.*` module names, but the current `protoc-gen-elixir` (0.16.0) emits `Umadb.V1.*` (lowercase `d`) and reformats the entire file. A raw regen therefore renames every module and breaks `lib/uma_db_client.ex`, `lib/uma_db_client/builder.ex`, and the tests. After regenerating you must re-apply the `Umadb` → `UmaDb` capitalization throughout.

The proto changes rarely, so a version bump often needs only the header comment on line 1 updated — but **always diff the new proto against the vendored one first**. History so far: byte-identical from 0.6.4 through 0.6.15, then **0.7.0 added `SequencedEvent.tracking_info`** (field 3, `optional TrackingInfo`); 0.7.1 through 0.7.16 are identical to 0.7.0; **0.7.17 added `ErrorType.CANCELLED_BY_SERVER`** (value 7, hand-edited in); 0.7.18 and 0.7.19 are identical to 0.7.17; **0.8.0 added `ReadRequest.after`** (field 7, `optional uint64`, exclusive; hand-edited in); **0.8.1 added the `GetServerInfo` RPC** with `ServerInfoRequest`/`ServerInfoResponse` (hand-edited in), plus comment-only changes; 0.8.2, 0.8.3 and 0.8.5 through 0.8.7 changed comments only (0.8.4 never reached crates.io, so the client skipped it).

When a change is small like that, hand-edit the vendored file rather than regenerating — it avoids the module renaming described above. Copy the style of a neighbouring field.

### Prerequisites (one-time)

- [`protoc`](https://grpc.io/docs/protoc-installation/) — the Protocol Buffers compiler.
- The Elixir protobuf plugin, installed as an escript on your `PATH`:

  ```bash
  mix escript.install hex protobuf
  # ensure ~/.mix/escripts is on your PATH
  ```

### Steps

1. Fetch the target proto version from crates.io and extract it:

   ```bash
   VERSION=0.8.7
   curl -sSL "https://crates.io/api/v1/crates/umadb-proto/${VERSION}/download" \
     -H "User-Agent: umadb-client-dev" -o "/tmp/umadb-proto-${VERSION}.crate"
   tar xzf "/tmp/umadb-proto-${VERSION}.crate" -C /tmp
   # proto now at /tmp/umadb-proto-${VERSION}/proto/v1/umadb.proto
   ```

   **If crates.io does not have the version (a 404), stop the release** and wait until it is published; do not take the proto from the GitHub tag instead.

   (If you already have the crate locally, e.g. via a Rust build, it lives under `~/.cargo/registry/src/*/umadb-proto-${VERSION}/proto/v1/umadb.proto`.)

2. Diff it against the currently vendored proto first. If there is no change, stop — just update the header comment version.

3. Run `protoc` to generate the Elixir module:

   ```bash
   protoc --elixir_out=plugins=grpc:./lib \
          --proto_path="/tmp/umadb-proto-${VERSION}/proto" \
          v1/umadb.proto
   ```

4. `protoc` writes to `lib/v1/umadb.pb.ex` (following the proto path). Move it into this project's layout and update the header comment with the proto version:

   ```bash
   mv lib/v1/umadb.pb.ex lib/uma_db/v1/uma_db.pb.ex
   rmdir lib/v1 2>/dev/null || true
   ```

5. Re-apply the `Umadb.V1` → `UmaDb.V1` renaming (see the warning above).

6. Format and verify:

   ```bash
   mix format
   mix compile
   mix test
   ```

If the proto adds or changes fields, also update the hand-written convenience constructors in `lib/uma_db_client/builder.ex` and the public API in `lib/uma_db_client.ex` to surface them.

## Releasing

Publishing is CI-driven: `.github/workflows/publish.yml` runs `mix hex.publish` when a **GitHub Release is published** (not on tag push alone). To cut a release: bump `@version` in `mix.exs`, update the proto header comment / README version references, add a `CHANGELOG.md` entry, commit, tag `vX.Y.Z`, push, then create the GitHub Release. Hex releases are immutable once published.
