# Backlog

Findings from a read of the repository at v0.7.7 on 2026-09-21. Nothing here is
fixed; this is the list to work from.

Ranked by what it costs against what it buys, not by severity alone. The top
three are cheap and unblock the rest — in particular, **item 1 is a one-word
change and nothing else on this list can be verified until it lands.**

The longer-form reasoning behind each item is in the Obsidian vault under
`projects/evntd/uma_db_client/`. This file is the worklist; the vault has the
why.

**This file is internal.** `mix.exs` sets no `:files` key, so Hex's default file
set applies, and `BACKLOG.md` should not match it — but confirm that on the next
release, since the repo is private and the package is public. `mix hex.build`
prints the file list it would publish. If it turns up there, either add an
explicit `files:` to `package/0` or move this file out of the repository root.

## Summary

| # | Item | Effort | Ship with |
| --- | --- | --- | --- |
| 1 | The entire test suite is skipped | one word | now |
| 2 | `:jason` is used but undeclared | 1 line | now |
| 3 | `CLAUDE.md` misdescribes the test setup | 1 line | now |
| 4 | Decide the `grpc ~> 1.0` numbering question | a decision, then ~1 hour | 0.7.8 |
| 5 | HexDocs has no "view source" links | 2 lines | 0.7.8 |
| 6 | Stale `umadb_client-*.tar` in `.gitignore` | 1 line | 0.7.8 |
| 7 | `read/2` still offers the deprecated `:subscribe` | 3 lines, mildly breaking | 0.8.0 |
| 8 | Mid-stream errors destroy the server's status code | ~half a day | 0.8.0 |
| 9 | No per-call timeout, deadline or metadata | ~half a day, API change | 0.8.0 |
| 10 | `ReadResponse.head` is discarded | needs a design decision | 0.8.0 |
| 11 | The proto's error taxonomy is unused | needs a design decision | 0.8.0 |
| 12 | `:encode`/`:decode` are unvalidated, and the resolver is duplicated | ~2 hours | 0.8.0 |
| 13 | `:raw_data` is rejected by the function its docs point at | ~1 hour | 0.8.0 |
| 14 | README's application setup is wrong for grpc 1.0 | ~1 hour, docs only | with 4 |
| 15 | The CHANGELOG disagrees with the git tags | ~1 hour, docs only | anytime |

Three more items are not in the table because they need no work. Item 16 was
checked and is fine, recorded so it is not checked again. Items 17 and 18 are
outside this repo: not this repo's to fix, but this repo's problem.

---

## Do these first

### 1. The entire test suite is skipped

`test/uma_db_client_test.exs:364`

```elixir
@moduletag :skip
describe "live server" do
```

`@moduletag` is module-scoped in ExUnit regardless of where it appears in the
module body. Placed here it reads as though it scopes the `describe` block
beneath it; it does not. It tags **all 42 tests plus the `doctest
UmaDbClient.Builder` on line 7** — every assertion in the repository.

Both workflows run `mix test`. `build.yml` gates pull requests and pushes to
`main`; `publish.yml` gates `mix hex.publish`. Neither asserts anything today,
and Hex releases are immutable.

**Fix:** `@moduletag :skip` → `@describetag :skip`.

Then expect to spend a little time on whatever the 42 tests turn up. They have
never run in CI, so treat a first green run as unverified until seen.

Note also that the comment on line 363 cannot work as written:

```
# Run with: UMADB_TARGET=localhost:50051 mix test --include integration
```

There is no `:integration` tag anywhere in the repo, and ExUnit treats `:skip`
specially — a skipped test is reported skipped regardless of `--include` and
`--exclude`, so even the right tag name would not turn these on. If the
integration tests should be runnable on demand, they need a real tag:

```elixir
@describetag :integration
```

plus `ExUnit.configure(exclude: [:integration])` in `test/test_helper.exs`, at
which point `mix test --include integration` does what the comment claims.

### 2. `:jason` is used but undeclared

`mix.exs:28-32`

Jason appears in the facade tests (lines 78-90, 106-225) and in the doctests. It
is not in `deps/0`. It resolves only because `grpc` 0.11.5 declares it as a
non-optional dependency.

That is a latent break, and item 4 is what would trigger it: the grpc 1.0 line
restructured its dependencies substantially. With the suite skipped, it would
break silently.

**Fix:** `{:jason, "~> 1.4", only: [:dev, :test]}`.

### 3. `CLAUDE.md` misdescribes the test setup

`CLAUDE.md:24` reads:

> `test/` — ExUnit tests; unit tests (no server) + integration tests tagged `:skip`

That is the intent, and it is the sentence a reader checks when they wonder
whether the suite means anything. Correct it when item 1 lands.

---

## Ship with 0.7.8

The alignment bump itself is five files and about fifteen insertions, per the
procedure in `CLAUDE.md`. The items below cost almost nothing extra once the
release is already open.

UmaDB 0.7.8 shipped upstream on 2026-08-19. Worth noting that this repo has no
`upstream-release-check.yml` — `terraform-aws-umadb` has one and raises its own
bump PR, which is why that repo keeps pace and this one does not. Adding an
equivalent watcher on `umadb-proto` is a reasonable item in its own right.

### 4. Decide the `grpc ~> 1.0` numbering question

`mix.exs:29`, `{:grpc, "~> 0.11"}`, unchanged since the initial commit.

This is the most consequential line in the repository. It admits only grpc
0.11.x; every 0.11.x carries CVE-2026-48853 (critical, erlpack RCE) plus three
highs, fixed only in 1.0. So `:evntd` and its seed app template each declare
`{:grpc, "~> 1.0", override: true}`, and both copies are load-bearing, because
Mix honors `override:` only in the top-level project. Only a release cut from
here retires them.

**The surface that has to survive the bump is four modules wide:**
`GRPC.Stub.connect/2`, the five generated `DCB.Stub` calls, `GRPC.RPCError`, and
`GRPC.Status.internal/0`. `GRPC.Credential` never appears — TLS is the caller's,
via `connect/2`'s options passthrough. The adapter question likely never reaches
this library for the same reason.

**Two things to check rather than assume:**

- whether `:jason` survives as a transitive dependency of the 1.0 line (see
  item 2);
- whether `GRPC.Status` and `GRPC.RPCError` moved namespace under `:grpc_core`.

**The decision, which is the actual blocker.** Two workable requirements:

- `{:grpc, "~> 0.11 or ~> 1.0"}` keeps every consumer resolvable and drops both
  overrides immediately.
- `{:grpc, "~> 1.0"}` is cleaner and strands nothing that matters — the only
  consumer that would care is `showandtally/website`, pinned to a git ref and
  unaffected either way.

The friction is not technical. This repo's version number is a claim about which
UmaDB server it targets, so a release that changes a dependency requirement but
must also keep a number meaning "UmaDB 0.7.8" makes the version tell two stories
at once, and there is no second number available for the other one.

Recommendation: put the widening **into** 0.7.8 rather than after it and say so
plainly in the CHANGELOG. The alternative is a 0.7.9 that claims to target a
UmaDB version that does not exist.

### 5. HexDocs has no "view source" links

`mix.exs:43-53`. `docs/0` sets `main:` and `extras:` and nothing else.
`@source_url` already exists on line 5 and `package/0` uses it.

```elixir
source_url: @source_url,
source_ref: "v#{@version}",
```

Commit `d6e0c9b "Fix source_url"` fixed the package link and left this one,
which is why it has survived eight releases.

### 6. Stale `umadb_client-*.tar` in `.gitignore`

`.gitignore:20`. The package is `uma_db_client`, with an underscore. Left over
from the repository rename, so `mix hex.build` output is not actually ignored.

Same rename fossil as the git URL in item 17.

---

## Needs a design decision, so 0.8.0 rather than 0.7.8

Items 7 through 13 change behavior or API. Grouping them into one minor release
is cheaper than dribbling them out, and 0.8.0 is the natural home given the
version convention.

### 7. `read/2` still offers the deprecated `:subscribe`

`lib/uma_db_client.ex:203` documents it and `:213` forwards it. The proto marks
it `deprecated: true` at `lib/uma_db/v1/uma_db.pb.ex:81`, and `subscribe/2` is
the replacement.

Mildly breaking for anyone passing it, which as far as the org goes is nobody.
Remove the `@doc` bullet and the `Keyword.get`.

### 8. Mid-stream errors destroy the server's status code

`lib/uma_db_client.ex:257-267`:

```elixir
{:error, reason} ->
  raise GRPC.RPCError,
    status: GRPC.Status.internal(),
    message: "stream error from #{inspect(response_module)}: #{inspect(reason)}"
```

The status is **synthesized**. Whatever the server actually said — unavailable,
deadline exceeded, failed precondition — becomes `internal`, surviving only as
`inspect(reason)` inside a message string. A caller that rescues
`GRPC.RPCError` and switches on `status` sees `internal` for every stream-side
failure.

**Fix:** when `reason` is already a `%GRPC.RPCError{}`, re-raise it unchanged, or
at minimum preserve its `status`. Synthesize `internal` only for reasons that
are not already RPC errors.

Worth knowing how this lands downstream: `evntd/evntd`'s backend enumerates these
streams with no `try/rescue` and runs the subscription pump under `spawn_link`
(`lib/evntd/event_store/uma_db.ex:279`), so a mid-stream error arrives at the
subscriber as an exit signal. The README's `try/rescue` advice is taken nowhere
in the org.

### 9. No per-call timeout, deadline or metadata

Every `Stub.*` call in `lib/uma_db_client.ex` is made with two arguments.
`GRPC.Stub`'s third options argument — where a timeout, a deadline, or per-call
metadata would go — is exposed by nothing. `connect/2` passes options through, so
connection-level settings are reachable; nothing per-call is.

Per-call timeouts, per-call metadata and the missing API-key authentication are
one structural gap, not three. The README admits only the last.

This also undercuts the README's own idempotency guidance, which tells the caller
to retry after an ambiguous timeout: the client offers no timeout to have been
ambiguous about.

**Fix:** thread a `:call_opts` (or similar) keyword through `append/3`, `head/1`,
`get_tracking_info/2`, `read/2` and `subscribe/2` into the stub's third argument.
Additive, so not breaking.

### 10. `ReadResponse.head` is discarded

`flatten_sequenced_events/2` keeps `Map.fetch!(response, :events)` and nothing
else, so the log head the server reports alongside each batch is dropped.

This is a genuine design question rather than a bug: surfacing it means changing
what `read/2` returns, or adding a second function, or threading it out of band.
Nothing downstream reads it today, so there is no pressure — but see item 16,
where 0.7.8 starts setting it per chunk.

### 11. The proto's error taxonomy is unused

`UmaDb.V1.ErrorResponse` and its `ErrorType` enum (`IO`, `SERIALIZATION`,
`INTEGRITY`, `CORRUPTION`, `INTERNAL`, `AUTHENTICATION`, `INVALID_ARGUMENT`) are
defined in the vendored proto, are the response type of **none** of the five
RPCs, and are referenced **nowhere** in `lib/`.

What callers get instead is a bare `%GRPC.RPCError{}` passed through untouched.
Downstream the taxonomy gets reimplemented by hand, once:
`evntd/evntd/lib/evntd/event_store/uma_db.ex:243` matches
`%GRPC.RPCError{status: 9}` with a comment explaining that 9 is
`FAILED_PRECONDITION`. Anything finer means string-matching
`integrity error: condition failed`.

**The decision:** either normalize errors here (`{:error, :concurrency_error}`
for status 9 at minimum, which is the one every caller needs), or document
explicitly that error interpretation is the caller's job and that the enum is
vestigial. Doing neither is what costs, because it looks like the library offers
a taxonomy when it does not.

### 12. `:encode`/`:decode` are unvalidated, and the resolver is duplicated

`__using__/1` unquotes both values straight into the generated function bodies
with no check. `use UmaDbClient, encode: "Jason"` compiles cleanly and dies at
the first append with a `FunctionClauseError` naming neither the option nor the
using module.

The resolver accepts a 1-arity function, a `{module, function}` tuple, or a bare
module, has no fallback clause, and is **written twice with identical clause
order** — `lib/uma_db_client/builder.ex:39-45` and
`lib/uma_db_client/event.ex:68-75`. Changing the accepted shapes means changing
both, and nothing enforces that they agree.

**Fix:** validate the shape in `__using__/1` and raise a `CompileError` naming
the option; extract the resolver into one private module used by both call sites.

### 13. `:raw_data` is rejected by the function its docs point at

`@event_opts` at `lib/uma_db_client/builder.ex:17` lists
`[:type, :tags, :data, :metadata, :uuid]` and not `:raw_data`, so
`validate_event_opts!/1` raises on it. It works only through the generated
facade, where `__encode_opts__/2` rewrites it to `:data` first.

So `Builder.event(type: "Foo", raw_data: <<1, 2>>)` raises an error that reads
like a typo report rather than a layering rule — and the README documents
`:raw_data` in a section a reader may not associate with the restriction.

**Fix:** either accept `:raw_data` in `Builder.event/1` directly (it is a
one-line rewrite there), or add a dedicated clause to `validate_event_opts!/1`
whose message explains that `:raw_data` is a facade option. The second is less
work and more honest about the layering.

---

## Documentation

### 14. README's application setup is wrong for grpc 1.0

`README.md:26-41` tells the reader to add `{GRPC.Client.Supervisor, []}` to their
supervision tree and warns that `connect/2` raises without it.

grpc 1.0 removed `GRPC.Client.Supervisor`. The `:grpc` application now starts its
own `GRPC.Client.Application`, which brings up the registry and dynamic
supervisor that connecting needs. `evntd/evntd` already documents this, at
`lib/evntd/event_store/uma_db.ex:100-113`, and declares no gRPC supervisor.

A new consumer on the org's mandated grpc version, following this repo's own
README, gets a failure the README cannot explain. Fix alongside item 4.

### 15. The CHANGELOG disagrees with the git tags

The entry describing the `use UmaDbClient` facade and the breaking `event/4` →
`event/1` rewrite was first written as `[0.6.14]`, retitled `[0.7.2]` in commit
`4d3d33e`, then retitled again to `[0.7.3]` in commit `2951ec3`. The tags
`v0.6.14` and `v0.7.2` both exist, both were published, and **neither has an
entry**.

So the published history credits the facade and `tracking_info` to 0.7.3, while
the code landed at 0.6.14 and 0.7.2 respectively. Hex ships `CHANGELOG.md` and
ExDoc lists it as an extra, so this is what HexDocs shows.

**Fix:** restore entries for 0.6.14 and 0.7.2 describing what actually shipped in
each, and leave 0.7.3 as the alignment bump it really was. Until then: to date a
feature in this repo, use `git tag` and commit stats, not the CHANGELOG.

---

## Checked and fine

Recorded so the work is not repeated.

### 16. 0.7.8's chunked read responses are safe

UmaDB 0.7.8 splits large `ReadResponse` and `SubscribeResponse` payloads across
several stream messages to stay under the gRPC size limit, and sets `head` on
each chunk. This was flagged as the thing to verify before rolling 0.7.8 into
production.

Verified 2026-09-21: `Stream.flat_map` consumes every message on the stream and
concatenates their `events`, so a response split into five chunks yields the same
flat sequence as one chunk would. No `.proto` changed between 0.7.2 and 0.7.8, so
the schema is stable. The per-chunk `head` is discarded, but `head` was already
being discarded (item 10) and nothing downstream reads it.

No action needed. The residual risk is that nothing tests it, which is item 1.

---

## Not this repo's to fix, but this repo's problem

### 17. `showandtally/website` runs the initial commit, via the pre-rename URL

`showandtally/website/mix.lock:51`:

```
"uma_db_client": {:git, "git@github.com:evntd/umadb_client.git", "c660ab29...", [branch: "main"]},
```

`c660ab2` is the initial commit of 2026-05-17. Production on showandtally.com
therefore runs a build of this library that predates every published release: no
Hex package, no `use UmaDbClient` facade, no `UmaDbClient.Event`, the old
positional `Builder.event/4`, and no `tracking_info`.

It also fetches from `evntd/umadb_client` — this repo's **pre-rename name** —
and works only because GitHub still redirects it. That redirect is not a
guarantee; it disappears if anyone ever creates a repo at the old path.

Worth moving to a Hex version pin the next time that repo is touched.

### 18. Nothing in the org checks that the client can still talk to the server

The server bump bot, the Packer verify script and the Terraform module all check
that the UmaDB **server** starts. None of them check that the pinned **client**
still speaks its protocol, and with the suite here skipped, neither does this
repo. A wire-level change would first surface as a broken website after an AMI
roll.

Item 1 is the cheapest part of the answer. A genuine end-to-end check — the
integration tests in this repo, run against a real server in CI — is the rest of
it, and is worth considering once item 1 makes them runnable.
