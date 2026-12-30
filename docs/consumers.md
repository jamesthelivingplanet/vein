# Consumer contract: a poller

This is what a consumer of a Vein inbox does. The example consumer is a worker, an agent runner that
reads an inbox named `agent`. The token is `YOUR_TOKEN` (read grant `read:agent`), the server is
`https://vein.example.com:PORT`.

## The contract

1. **Every 60 seconds, claim.** `POST /v1/inboxes/agent/claim`.
   - `204`: nothing to do. Sleep.
   - `200`: you now hold one message until `lease_until` (the inbox lease is **2 hours**).
   - `401`/`403`: your token is wrong or lacks the grant; stop and tell a person. Do not retry in a tight loop.
2. **Dedupe by message id.** `message.id` is unique and stable. Keep a record of the ids you have
   finished (or are working on). A message can come back (lease expired, `release`, a restart in the
   middle of work), so if you see an id you already completed, `ack` it again with the new `claim_id`
   and move on without redoing the work.
3. **If there is an attachment, download it** before starting: `GET /v1/messages/ID/attachment`.
   `message.attachment` has `name`, `content_type`, `size` and `sha256`; check the hash of what you
   downloaded. Hand the file (a path) and the `text` to the agent.
4. **Ack when the work is finished,** not when you start: `POST /v1/messages/ID/ack` with
   `{"claim_id": "..."}`. The 2-hour lease is there so a long job is not handed to someone else; if
   your job can run longer, finish within the lease or accept that it may be claimed again.
5. **Release with the error on failure:** `POST /v1/messages/ID/release` with
   `{"claim_id": "...", "error": "what went wrong"}`. The message goes back in the queue (or becomes
   `dead` after `max_attempts`, default 5, and then a person decides). Releasing counts as an attempt.
6. **`409` on ack or release** means your `claim_id` is stale: the lease ran out and the message was
   handed on (or already finished). Drop it; someone else owns the work now.
7. Crash safety: if the worker dies mid-job, do nothing. The lease expires and the message returns by itself.

Messages are claimed oldest first, one at a time. Text is at most 16 KiB, a file at most 15 MiB.

## curl

```sh
BASE=https://vein.example.com:PORT
AUTH="Authorization: Bearer YOUR_TOKEN"

# 1. claim (204 = empty)
curl -sS -X POST -H "$AUTH" -w '\n%{http_code}\n' "$BASE/v1/inboxes/agent/claim"
# {"message":{"id":"MESSAGE_ID","text":"...","attempts":0,"attachment":{"name":"report.pdf",...}},
#  "claim_id":"CLAIM_ID","lease_until":1767225600}

# 3. download the attachment, if message.attachment is present
curl -sS -H "$AUTH" -o report.pdf "$BASE/v1/messages/MESSAGE_ID/attachment"
sha256sum report.pdf          # compare with message.attachment.sha256

# 4. ack when finished
curl -sS -X POST -H "$AUTH" -d '{"claim_id":"CLAIM_ID"}' "$BASE/v1/messages/MESSAGE_ID/ack"

# 5. or release with the error
curl -sS -X POST -H "$AUTH" -d '{"claim_id":"CLAIM_ID","error":"the build failed: exit 2"}' \
  "$BASE/v1/messages/MESSAGE_ID/release"
```

## Pseudocode

```text
seen = persistent set of finished message ids

loop forever:
    response = POST /v1/inboxes/agent/claim
    if response.status == 204:
        sleep 60; continue
    if response.status in (401, 403):
        alert a person; sleep 600; continue
    if response.status != 200:
        sleep 60; continue                       # server trouble: just try again

    msg, claim_id = response.message, response.claim_id

    if msg.id in seen:                           # came back after we already did it
        POST /v1/messages/{msg.id}/ack {claim_id}
        continue                                 # (no sleep: there may be more)

    try:
        path = none
        if msg.attachment:
            path = download GET /v1/messages/{msg.id}/attachment
            verify sha256(path) == msg.attachment.sha256
        run the agent with (msg.text, path)       # may take up to the 2 h lease
        status = POST /v1/messages/{msg.id}/ack {claim_id}
        if status == 200: seen.add(msg.id)
        # a 409 here means the lease ran out; the result may be duplicated by whoever has it now
    except error:
        POST /v1/messages/{msg.id}/release {claim_id, error: describe(error)}

    # no sleep after real work: claim again right away; sleep only on 204
```

## Through MCP or UTCP instead

An agent can drive the queue itself: connect it to `POST /mcp` (or load `GET /utcp`) with the same
bearer token, and it gets `claim_next`, `ack_message`, `release_message`, `get_attachment` (images
and small text files inline) and the rest. The rules above are the same. The `inbox` argument is
optional when the token can read only one inbox.
