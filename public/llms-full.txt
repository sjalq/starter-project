# Lamdera Starter Kit — LLM Agent Guide

> Generated from `src/Agent/Manifest.elm`. API v1.0.0 (manifest v1).
> All endpoints are `POST /_r/<name>` with `Content-Type: application/json`. Always use `curl`, never WebFetch.

---

## 1. Secure Device Authorization Loop

1. **Request a device code** (no auth required):
   ```bash
   curl -s -X POST "http://localhost:8000/_r/agentRequestAuth" \
     -H "Content-Type: application/json" \
     -d '{"agent_name": "Claude Agent", "agent_emoji": "🤖"}'
   ```
   Response contains:
   - `device_code`: **KEEP SECRET**. Never place it in a URL or share it with anyone.
   - `user_code`: Human-verifiable code (e.g. `K7M2-P9QX`).
   - `authorization_url`: Link containing only `user_code` (`/authorize?code=K7M2-P9QX`).
   - `expires_in` (seconds) and `poll_interval` (seconds).

2. **Ask the human to approve**:
   Present `authorization_url` and `user_code` so the human can verify the code matches before clicking **Authorize**.

3. **Poll for the bearer token** (honour `poll_interval`, polling faster than 3s returns `slow_down`):
   ```bash
   curl -s -X POST "http://localhost:8000/_r/agentPollAuth" \
     -H "Content-Type: application/json" \
     -d '{"device_code": "<your-secret-device-code>"}'
   ```
   - `status: "pending"` -> wait `poll_interval` seconds and retry.
   - `status: "slow_down"` -> wait at least `poll_interval` seconds before retrying.
   - `status: "approved"` -> response includes `token` (`lsk_<id>_<secret>`). **Single-use**: the pending record is deleted immediately on pickup.
   - `status: "denied"` or `"expired"` -> stop polling.

---

## 2. Session Bootstrap & Work Loop

1. **One-call bootstrap** at the start of every session:
   ```bash
   curl -s -X POST "http://localhost:8000/_r/agentBoot" \
     -H "Content-Type: application/json" \
     -H "Authorization: Bearer lsk_<id>_<secret>" \
     -d '{}'
   ```
   Check `api_version` and `manifest_version`. If they changed since your last session, re-fetch `POST /_r/agentGuide`.

2. **Mutate demo notes atomically** with an `idempotency_key`:
   ```bash
   curl -s -X POST "http://localhost:8000/_r/agentApply" \
     -H "Content-Type: application/json" \
     -H "Authorization: Bearer lsk_<id>_<secret>" \
     -d '{
       "idempotency_key": "note-batch-001",
       "ops": [
         {"op": "create_note", "tmp_id": "n1", "title": "Hello", "body": "Created via agentApply"},
         {"op": "update_note", "id": "tmp:n1", "body": "Updated in the same atomic batch"}
       ]
     }'
   ```

---

## 3. Endpoints Catalog

| Endpoint | URL | Description |
|----------|-----|-------------|
| `agentGuide` | `POST /_r/agentGuide` | NO AUTH REQUIRED. Returns the full LLM guide as JSON ({ ok, format, api_version, manifest_version, guide }). Always use curl, never WebFetch. |
| `agentRequestAuth` | `POST /_r/agentRequestAuth` | NO AUTH REQUIRED. Start the device authorization flow. Returns a secret device_code (keep private, NEVER put in a URL), a human-verifiable user_code (XXXX-XXXX), and an authorization_url. Present the authorization_url and user_code to the human user, then poll agentPollAuth with device_code. |
| `agentPollAuth` | `POST /_r/agentPollAuth` | NO AUTH REQUIRED. Poll for the result of a device authorization using your secret device_code. Returns status: pending, slow_down, denied, expired, or approved (with single-use bearer token). Honour poll_interval. |
| `agentBoot` | `POST /_r/agentBoot` | ONE-CALL bootstrap (Bearer auth). Returns api_version, manifest_version, your agent identity, rate limit status, your owner's demo notes, endpoints catalog, ops vocabulary, and error glossary. |
| `agentRead` | `POST /_r/agentRead` | Read all demo notes owned by your token's user (Bearer auth). |
| `agentApply` | `POST /_r/agentApply` | Atomically apply a batch of ops to your owner's demo notes (Bearer auth). Supports tmp_id forward references (tmp:<label>) and optional per-token idempotency_key for safe retries. Max 50 ops per batch. |

---

## 4. Operations Vocabulary (`agentApply`)

All operations in `ops` execute atomically (max 50 ops per batch). Any failure rolls back the whole batch.

- **`create_note`**: Create a new demo note owned by the token's user. Returns its server-assigned id in id_map when tmp_id is provided.
- **`update_note`**: Patch an existing note owned by the token's user. Omitted fields stay unchanged.
- **`delete_note`**: Delete an existing note owned by the token's user.

---

## 5. Error Codes

| Code | Meaning |
|------|---------|
| `400` | Malformed JSON body or missing required field. |
| `401` | Missing, invalid, or revoked Bearer token (expected Authorization: Bearer lsk_<id>_<secret>). |
| `403` | You do not own the target resource. |
| `404` | Target resource not found. |
| `422` | Validation or op execution failed; entire batch rolled back. |
| `429` | Rate limit exceeded; wait for Retry-After seconds before retrying. |

---

## 6. Changelog

- **v1** (2026-11-30): Initial starter LLM guide system: agentGuide, secure RFC 8628 device auth (agentRequestAuth + agentPollAuth with separate user_code and device_code), agentBoot, and demo Notes CRUD (agentRead + atomic idempotent agentApply).
