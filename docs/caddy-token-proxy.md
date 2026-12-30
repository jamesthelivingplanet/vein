# Pattern: a Caddy token proxy for clients that cannot send a token

Some clients cannot attach an `Authorization` header (a hosted agent that only knows a URL, say).
A small proxy in front of Vein can add the token for them, but only for a narrow set of requests.
A working example is in [`examples/caddy-token-proxy/`](../examples/caddy-token-proxy/).

## The idea

A Caddy container sits in front of Vein on its **own port**.

- A request that carries its **own** `Authorization` header goes through to Vein untouched. Vein
  checks that token, so senders keep using their own `send:` tokens, uploads and posts included.
- A request **without** a header gets `Authorization: Bearer <token>` injected from a mounted Podman
  secret, but only for GET, HEAD and POST on an **allowlist** of paths. `DELETE` is never injected.
- Any other tokenless request (uploads, requeue, other inboxes, message lookup) is refused with `403`
  by Caddy itself.

The injected token should be a **narrow** one, for example `read:agent` only, never `admin`. Even on the
allowlist a tokenless client cannot send messages: Vein answers `403` because the reader has no `send:`
grant.

The network is the gate: anyone who can reach the proxy port *is* that token. Only give the port to
clients you would trust with the token (a private network, or firewall rules).

## Files

- [`Caddyfile`](../examples/caddy-token-proxy/Caddyfile): listens on `:8080` (a placeholder), fixed
  to the inbox `agent`, and forwards to Vein on host loopback.
- [`vein-proxy.container`](../examples/caddy-token-proxy/vein-proxy.container): a rootless Podman Quadlet
  with host networking, so Caddy can reach Vein on `127.0.0.1`. Vein stays on loopback; the proxy is the
  only way in.
- [`rotate-token.sh`](../examples/caddy-token-proxy/rotate-token.sh): reloads the secret from a file and
  restarts the proxy.

Adjust the placeholder port, the inbox name and the file paths to your layout.

## Setting it up

1. Create a narrow reader token into a private file (never from a command line that lands in shell history):

   ```sh
   vein token create proxy-reader --grants read:agent --out ~/vein-proxy/token
   ```

2. Put the Caddyfile and the unit under `~/vein-proxy/`, link the unit into
   `~/.config/containers/systemd/`, then `systemctl --user daemon-reload`.
3. Create the secret and start the proxy: `rotate-token.sh` does both.

## Rotating the token

Create a new token, swap the secret, restart, then revoke the old one:

```sh
vein token create proxy-reader-2 --grants read:agent --out ~/vein-proxy/token
~/vein-proxy/rotate-token.sh
vein token revoke proxy-reader
```

The client sees a `401` for a moment at worst.

## Notes

- `not header Authorization *` is what keeps the proxy from overriding a caller's own token.
- A tokenless `claim` through the proxy takes a real message, so the client must `ack` or `release` it.
- Caddy reads the secret per request with `{file./run/secrets/...}`; restart the container after
  changing the secret to be safe.
