# AGENTS.md

Guidance for AI agents working in this repository.

## Project Overview

Coffer is a small in-memory key/value server that speaks the Redis wire protocol (RESP). It listens on TCP port `:6379`, supports a handful of Redis commands, and persists write commands to an Append-Only File (`database.aof`). It is a single-binary Go application with no external dependencies and no subpackages.

## Working Protocol (read this first)

**Editing is not automatic.** Before modifying any source file, the agent MUST produce a written plan describing what it intends to change (files, functions, the before/after behavior, and the reasoning) and present it for the user's explicit approval. Do not apply edits, run builds, or otherwise mutate the codebase until the user has said yes.

- Default to investigation and explanation only: read files, run read-only commands, reproduce bugs, and report findings.
- If the task requires a code change, end the response with a concrete plan and ask for approval — do not proceed on assumption.
- Only after explicit user approval should the agent touch source files, the AOF, the binary, or any committed artifact.
- This rule overrides any "be autonomous / just do it" default elsewhere in the agent's instructions for this repository.

## Essential Commands

There is no Makefile, no CI config, and no test suite. Use the standard Go toolchain:

- **Build:** `go build -o coffer` (produces the `coffer` binary)
- **Run:** `go run .` or `./coffer` (starts listening on `:6379`, creates `database.aof`)
- **Test:** `go test ./...` (currently no `_test.go` files exist)
- **Vet:** `go vet ./...`
- **Format:** `gofmt -w .` or `go fmt ./...`
- **Tidy:** `go mod tidy`

The `go.mod` declares `go 1.26.6`; ensure your toolchain is at least that version or `go` will refuse to build.

## Architecture & Data Flow

All code is in package `main` at the repo root; there are no internal packages or modules.

- **`main.go`** — TCP server entry point. Listens on `:6379`, opens the AOF, accepts a connection, and runs the read/handle/write loop.
- **`resp.go`** — RESP serialization. Defines `Value` (the tagged-union for all RESP types), `Resp` (reader), and `Writer` (writer). Handles only `ARRAY` and `BULK` on read; marshals `string`, `bulk`, `array`, `null`, `error`.
- **`handler.go`** — Command implementations and the `Handlers` map that dispatches by uppercased command name. Each handler is `func(args []Value) Value`. Storage lives in two package-level maps guarded by `sync.RWMutex`: `SETs` (string→string) and `HSETs` (string→map[string]string).
- **`aof.go`** — Append-only file persistence. `NewAof` opens/creates the file and spawns a goroutine that calls `file.Sync()` once per second. `Write` marshals the command `Value` and appends it.

**Request flow:** TCP read → `Resp.Read` parses an array → first element is uppercased as the command → `Handlers[command]` dispatches → for `SET`/`HSET` the raw value is appended to the AOF before the handler runs → handler result is marshaled and written back.

## Conventions & Patterns

- **Command dispatch:** Add a new command by writing a `func(args []Value) Value` in `handler.go` and registering it in the `Handlers` map. Command names are keys in uppercase; incoming commands are uppercased before lookup.
- **Argument validation:** Each handler checks `len(args)` and returns `Value{typ: "error", str: "ERR ..."}` on mismatch — it does not panic.
- **Storage layout:** Two separate global maps + `sync.RWMutex` pairs. Writes take `Lock()`; reads take `RLock()`. `hgetall` uses `defer RUnlock()`.
- **Return values:** Use the `Value` struct literal with the appropriate `typ` field (`"string"`, `"bulk"`, `"null"`, `"array"`, `"error"`). Missing keys return `{typ: "null"}` which marshals to RESP null (`$-1\r\n`).
- **AOF eligibility:** Only write-type commands are persisted. Currently that is gated by an explicit `if command == "SET" || command == "HSET"` check in `main.go`, not by metadata on the handler — if you add a new write command, update this check.

## Gotchas

These are non-obvious or actively buggy behaviors an agent should be aware of before changing code:

- **Single-connection server.** `main.go` calls `l.Accept()` exactly once and then enters the read loop. It does not loop accepting new connections — the server serves one client for its lifetime. Any "make this a real server" change needs to wrap `Accept` in a loop (and likely `go handle(conn)` per connection).
- **AOF is not replayed on startup.** `NewAof` opens the file and reads nothing back, so data from a previous run is not restored into `SETs`/`HSETs`. The AOF currently only persists; it does not recover.
- **`HGETALL` returns values only, not key/value pairs.** Real Redis `HGETALL` returns alternating field and value bulk strings. This implementation iterates the inner map and emits only the values, so round-tripping through a real Redis client will be wrong. If a caller expects key/value pairs, fix `hgetall` in `handler.go` rather than working around it.
- **`fmt.Println` used with a format verb.** In `resp.go` the unknown-type branch uses `fmt.Println("Unknown type: %v", string(_type))` — `Println` does not interpret format verbs, so the literal `%v` is printed. Use `fmt.Printf` or `log` if you need formatting.
- **Ignored errors.** `aof.Write`'s return value is discarded in `main.go`, and `r.reader.Read(bulk)` in `readBulk` ignores its error. Be careful assuming write/read failures are surfaced.
- **Exported globals in `main` package.** `SETs`, `HSETs`, and their mutexes are capitalized (exported) despite being in package `main`. This has no effect outside the package but is a style choice to preserve when touching those declarations.
- **`coffer` binary is checked into git.** The compiled ELF binary lives at the repo root and is *not* covered by `.gitignore` (which uses the standard Go template that ignores `*.exe`/`*.test` but not Linux ELF binaries). Do not commit updated binaries unless intended; consider adding `/coffer` to `.gitignore`.
- **`database.aof` is created at runtime** in the working directory and is also not gitignored.

## Project Status

Early stage — three commits, no tests, no CI, no Makefile. The RESP layer and basic handlers (`PING`, `SET`, `GET`, `HSET`, `HGET`, `HGETALL`) work for happy paths; the AOF and connection handling are incomplete as noted above.
