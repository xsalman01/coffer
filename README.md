# Coffer

A small in-memory key/value server that speaks the Redis wire protocol (RESP), written in Go.

## Overview

Coffer listens on TCP `:6379`, supports a handful of Redis commands, and persists write operations to an Append-Only File (`database.aof`) which is replayed on startup to restore state. It is a single-binary Go application with no external dependencies and no subpackages — all code lives in package `main` at the repo root.

## Features

- RESP (REdis Serialization Protocol) serialization for arrays, bulk strings, simple strings, errors, and null.
- In-memory string key/value store (`SET` / `GET`) and hash store (`HSET` / `HGET` / `HGETALL`).
- `PING` command.
- Append-Only File persistence: writes are appended to `database.aof` and `fsync`ed once per second; on startup the AOF is replayed into memory.
- Multi-client TCP server (one goroutine per connection); pipelined commands are handled correctly.
- Replies to `COMMAND` / `HELLO` with empty arrays so `redis-cli` connects without warnings.
- Containerized with a multi-stage Docker build producing a tiny `scratch` image.

## Supported commands

| Command  | Args            | Description                                      |
| -------- | --------------- | ------------------------------------------------ |
| `PING`   | none            | Returns `PONG` (or echoes the first argument).   |
| `SET`     | key value       | Sets a string value. Returns `OK`.              |
| `GET`     | key             | Returns the value, or RESP null if absent.      |
| `HSET`    | hash field val  | Sets a field in a hash. Returns `OK`.            |
| `HGET`    | hash field      | Returns the field value, or RESP null if absent.|
| `HGETALL` | hash            | Returns all values in the hash (see caveats).   |

`COMMAND` and `HELLO` are accepted and return an empty array (`*0`) for client-compatibility only; no real introspection or RESP3 negotiation is performed.

## Requirements

- Go ≥ 1.26.6 (as declared in `go.mod`).
- [Redis CLI](https://redis.io/docs/manual/cli/) (or any RESP client) to interact with the server.
- Docker (optional, for the containerized run).

## Quick start

### From source

```bash
go run .
```

Or build and run the binary:

```bash
go build -o coffer
./coffer
```

Then in another terminal:

```bash
redis-cli
127.0.0.1:6379> PING
PONG
127.0.0.1:6379> SET name dopeman
OK
127.0.0.1:6379> GET name
"dopeman"
127.0.0.1:6379> HSET names u1 dopeman
OK
127.0.0.1:6379> HSET names u2 catty
OK
127.0.0.1:6379> HGET names u1
"dopeman"
127.0.0.1:6379> HGETALL names
1) "dopeman"
2) "catty"
```

State is restored across restarts from `database.aof`:

```bash
# stop the server, then:
go run .
redis-cli GET name      # still returns "dopeman"
```

### With Docker

```bash
docker compose up -d
```

The container exposes the server on host port **6380** (to avoid clashing with a host Redis), and persists `database.aof` to a bind-mounted `./data` directory.

```bash
redis-cli -p 6380
127.0.0.1:6380> PING
PONG
```

Stop and remove the container:

```bash
docker compose down
```

## Project structure

All code is in package `main` at the repo root.

| File         | Role                                                                                  |
| ------------ | ------------------------------------------------------------------------------------- |
| `main.go`    | TCP server entry point: opens the AOF, replays it, accepts connections in a loop, and runs the read/handle/write loop per connection. |
| `resp.go`    | RESP serialization: the `Value` tagged-union type, `Resp` reader, and `Writer` writer. Handles `ARRAY` and `BULK` on read; marshals `string`, `bulk`, `array`, `null`, `error`. |
| `handler.go`  | Command implementations and the `Handlers` map that dispatches by uppercased command name. Storage lives in two package-level maps (`SETs`, `HSETs`) guarded by `sync.RWMutex`. |
| `aof.go`     | Append-only file persistence: `NewAof` opens/creates the file and spawns a goroutine that `fsync`s once per second; `Write` appends a marshaled command; `Read` replays the file on startup. |

**Request flow:** TCP read → `Resp.Read` parses an array → first element is uppercased as the command → `Handlers[command]` dispatches → for `SET`/`HSET` the raw value is appended to the AOF → handler result is marshaled and written back.

## Known limitations / caveats

- **`HGETALL` returns values only**, not alternating field/value pairs. Real Redis `HGETALL` returns alternating field and value bulk strings; this implementation emits only the values, so round-tripping through a real Redis client will be wrong.
- **AOF persistence is gated to `SET` and `HSET`.** The eligibility check lives in `main.go` (`if command == "SET" || command == "HSET"`). Adding a new write command requires updating that check.
- **No authentication and no TLS.** Coffer is intended for local/dev use, not as a production-facing server.
- **No test suite yet.** Run `go vet ./...` and `go build` for basic sanity checking.

## License

[MIT](./LICENSE) © Salman Ahmad
