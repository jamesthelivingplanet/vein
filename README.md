<p align="center"><img src="assets/logo.svg" width="120" alt="Vein logo"></p>

# Vein

**A tiny inbox for your agents. Send work in, an agent claims it, nothing gets lost. Written in Blood.**

`Blood 0.0.26` · `pre-alpha` · `HTTP + UTCP + MCP` · `one binary`

Vein gives every agent its own named inbox. Something sends a message (some text, maybe a file). An agent claims it, does the work, and acks it when it's done. If the agent crashes or wanders off, the claim runs out and the message goes back in line. After five tries it's parked as dead, so you can see what went wrong instead of losing it.

One port speaks three ways: plain HTTP for scripts, UTCP for tool-calling agents, and MCP for everything else. Same tools, same rules, no adapters.

## Why Blood

One small native binary should be the whole thing: HTTP server, SQLite store, sweeper, CLI. Blood makes every function say what it's allowed to touch, ships SQLite written in Blood itself, and compiles to a single file with no runtime to install.

Fair warning: Blood is pre-alpha and its HTTP stack and crypto haven't been audited. Vein has no TLS and listens on `127.0.0.1` on purpose. Put a proxy or a private network in front of it, not the open internet.

## How a message lives

```
queued --claim--> claimed --ack--> done
  ^                  |
  |---- release -----|
  |---- lease runs out (attempt + 1)
                     |
                 5 attempts --> dead
```

Ack and release need the claim id you got when you claimed, so a slow agent can't ack a message that already went to someone else. Dead messages stay visible until you requeue or delete them.

## Quick start

```sh
scripts/dev build                      # writes dist/vein (needs Blood 0.0.26, clang, lld)
export VEIN_DATA=~/.local/share/vein

dist/vein inbox create agent
dist/vein token create sender --grants send:agent --out sender.token
dist/vein token create worker --grants read:agent --out worker.token

dist/vein serve                        # 127.0.0.1:8493, or set VEIN_PORT
```

Send something:

```sh
curl -H "Authorization: Bearer $(cat sender.token)" \
  -d '{"text": "look at the failing test"}' \
  http://127.0.0.1:8493/v1/inboxes/agent/messages
```

Claim it, then ack it:

```sh
curl -X POST -H "Authorization: Bearer $(cat worker.token)" \
  http://127.0.0.1:8493/v1/inboxes/agent/claim      # 204 when the inbox is empty

curl -X POST -H "Authorization: Bearer $(cat worker.token)" \
  -d '{"claim_id": "..."}' \
  http://127.0.0.1:8493/v1/messages/<id>/ack
```

Files go up first as raw bytes (`POST /v1/uploads?name=shot.png`), then ride along on the message as `upload_id`.

## API

| Route | What it does |
|---|---|
| `POST /v1/uploads?name=` | upload a file, get an `upload_id` |
| `POST /v1/inboxes/{inbox}/messages` | send a message |
| `POST /v1/inboxes/{inbox}/claim` | claim the next message |
| `GET /v1/inboxes/{inbox}` | inbox stats |
| `GET /v1/inboxes/{inbox}/messages?state=&limit=` | list messages |
| `POST /v1/messages/{id}/ack` · `release` · `requeue` | finish, give back, or retry a message |
| `GET /v1/messages/{id}` · `/attachment` | read a message or its file |
| `DELETE /v1/messages/{id}` | delete a message |
| `GET /utcp` · `POST /tools/{name}` · `POST /mcp` | the same tools for agents |
| `GET /healthz` | is it up |

## Tools

`claim_next`, `ack_message`, `release_message`, `get_message`, `get_attachment`, `list_messages`, `inbox_stats`, `requeue_message`, `delete_message`.

There's no send tool on purpose. Agents read their inbox; senders are your own scripts and clients.

## Tokens

Every request needs a bearer token, except `GET /healthz` and `GET /utcp`. Each token gets grants: `admin`, `send:INBOX` or `read:INBOX`. A sender can't read, a reader can't send, and one agent can't read another's inbox.

```sh
vein token list
vein token revoke NAME
```

Some MCP clients can't send headers yet. [`examples/caddy-token-proxy/`](examples/caddy-token-proxy/) shows a Caddy proxy that adds a read token for tokenless requests on an allowlist of routes, and passes your own token through untouched ([notes](docs/caddy-token-proxy.md)).

## Limits

- Lease: 600 s by default, 5 attempts (`vein inbox create NAME --lease-seconds N --max-attempts N`).
- 1000 queued messages per inbox, then `429`.
- 16 KiB of text and one 15 MiB file per message, 1 GiB of files in total.
- Unused uploads go after an hour, done messages after 3 days, and queued or dead ones after 14 days without a change. Claimed messages never expire.

## Run it for real

[`deploy/`](deploy/) has a systemd user unit and the install steps. Keep it on loopback and put your proxy in front. [`docs/consumers.md`](docs/consumers.md) describes how a polling worker should behave.

## Tests

```sh
scripts/dev test      # 24 unit tests, all in memory
scripts/smoke.sh      # 58 live checks against a throwaway server
```

`scripts/smoke.sh` needs a running server and its data folder: see the header of the script.

## Pairs well with

[Synapse](https://github.com/jamesthelivingplanet/synapse): one key to send your voice, a screenshot or anything you've copied into a Vein inbox.

## License

MIT
