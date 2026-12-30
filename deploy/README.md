# Deploying Vein (user service)

This folder holds a template. Nothing here installs anything for you.

## 1. Install the binary and the unit

```sh
scripts/dev build
mkdir -p ~/vein ~/.config/systemd/user
install -m 755 dist/vein ~/vein/vein.new && mv ~/vein/vein.new ~/vein/vein
ln -sfn "$PWD/deploy/vein.service" ~/.config/systemd/user/vein.service
systemctl --user daemon-reload
systemctl --user enable --now vein.service
```

The binary built through `scripts/blood-nix.sh` is linked against the glibc of the nix shell that built
it. Keep that store path from being garbage-collected (for example `nix-store --add-root GCROOT -r
/nix/store/...-glibc-...`), or the service stops starting after a `nix-collect-garbage`.

## 2. Make inboxes and tokens

```sh
~/vein/vein inbox create YOUR_INBOX --lease-seconds 7200
~/vein/vein token create sender-name --grants send:YOUR_INBOX --out ~/.config/vein/secrets/sender-name
~/vein/vein token create worker-name --grants read:YOUR_INBOX --out ~/.config/vein/secrets/worker-name
```

## 3. Put a proxy or a private network in front

Vein listens on `127.0.0.1` and has no TLS. Reach it from other machines through a TLS reverse proxy, or
over a private network such as a VPN, and restrict who can connect to that port. Vein's own tokens are the
second gate. Do not expose it on the open internet. A proxy that adds a token for clients that cannot send
one is described in [`../docs/caddy-token-proxy.md`](../docs/caddy-token-proxy.md).


## 4. Backups

Back up `~/.local/share/vein/vein.db` with `sqlite3 vein.db ".backup FILE"` (a plain copy of a live
database can be torn) and the `files/` folder next to it.
