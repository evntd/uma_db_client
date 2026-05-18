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

`umadb_client` is an Elixir Hex package (v0.1.0, requires Elixir ~> 1.18) — currently a scaffold with no external dependencies. It is intended as a client library for UmaDB.

- `lib/uma_db_client.ex` — root `UmaDbClient` module; public API wrapping `UmaDb.V1.DCB.Stub`
- `lib/uma_db_client/builder.ex` — `UmaDbClient.Builder` convenience constructors
- `lib/uma_db/v1/uma_db.pb.ex` — hand-written generated proto file (`UmaDb.V1.*` messages + `UmaDb.V1.DCB.Stub`)
- `test/` — ExUnit tests; unit tests (no server) + integration tests tagged `:skip`

Elixir conventions in use: `@moduledoc`/`@doc` with embedded `iex>` doctest examples, formatter enforced via `.formatter.exs`.
