#!/usr/bin/env node

/**
 * generate-llm-guide.js
 *
 * Generates BOTH:
 *   1. public/llm_guide.md        (static markdown file)
 *   2. src/Agent/GuideText.elm    (compiled into Elm for POST /_r/agentGuide)
 *
 * Parses src/Agent/Manifest.elm so the API version, endpoints, ops, errors,
 * and changelog in the guide are always in sync with the running server.
 *
 * Run:  node scripts/node/generate-llm-guide.js
 * Or:   automatically via compile.sh / compile.js / compile.ps1
 */

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '../..');
const OUT_MD = path.join(ROOT, 'public', 'llm_guide.md');
const OUT_LLMS_FULL = path.join(ROOT, 'public', 'llms-full.txt');
const OUT_LLMS_TXT = path.join(ROOT, 'public', 'llms.txt');
const OUT_WELL_KNOWN = path.join(ROOT, 'public', '.well-known', 'llms.txt');
const OUT_ELM = path.join(ROOT, 'src', 'Agent', 'GuideText.elm');

function readFile(relPath) {
  return fs.readFileSync(path.join(ROOT, relPath), 'utf8');
}

function extractStringValue(content, name) {
  const re = new RegExp(`${name}\\s*(?::\\s*\\w+\\s*)?\\n${name}\\s*=\\s*\\n?\\s*"([^"]*)"`, 'm');
  const m = content.match(re);
  return m ? m[1] : null;
}

function extractIntValue(content, name) {
  const re = new RegExp(`${name}\\s*(?::\\s*\\w+\\s*)?\\n${name}\\s*=\\s*\\n?\\s*(\\d+)`, 'm');
  const m = content.match(re);
  return m ? parseInt(m[1], 10) : null;
}

function extractChangelog(content) {
  const entries = [];
  const re = /\{\s*ver\s*=\s*(\d+)\s*,\s*what\s*=\s*"((?:[^"\\]|\\.)*)"\s*,\s*when\s*=\s*"([^"]+)"\s*\}/gs;
  let m;
  while ((m = re.exec(content)) !== null) {
    entries.push({
      ver: parseInt(m[1], 10),
      what: m[2].replace(/\\"/g, '"'),
      when: m[3],
    });
  }
  return entries;
}

function extractEndpoints(content) {
  const endpoints = [];
  const re = /ep\s+"(\w+)"\s*\n\s*"((?:[^"\\]|\\.)*)"/g;
  let m;
  while ((m = re.exec(content)) !== null) {
    endpoints.push({
      name: m[1],
      description: m[2].replace(/\\n/g, ' ').replace(/\\"/g, '"'),
    });
  }
  return endpoints;
}

function extractOps(content) {
  const ops = [];
  const re = /opEntry\s+"(\w+)"\s*\n\s*"((?:[^"\\]|\\.)*)"/g;
  let m;
  while ((m = re.exec(content)) !== null) {
    ops.push({
      name: m[1],
      description: m[2].replace(/\\n/g, ' ').replace(/\\"/g, '"'),
    });
  }
  return ops;
}

function extractErrors(content) {
  const errors = [];
  const re = /\(\s*"(\d+)"\s*,\s*E\.string\s*"((?:[^"\\]|\\.)*)"\s*\)/g;
  let m;
  while ((m = re.exec(content)) !== null) {
    errors.push({ code: m[1], description: m[2].replace(/\\"/g, '"') });
  }
  return errors;
}

function generateGuide() {
  const manifestSrc = readFile('src/Agent/Manifest.elm');
  const apiVersion = extractStringValue(manifestSrc, 'apiVersion') || '?.?.?';
  const manifestVersion = extractIntValue(manifestSrc, 'manifestVersion') || '?';
  const changelog = extractChangelog(manifestSrc);
  const endpoints = extractEndpoints(manifestSrc);
  const ops = extractOps(manifestSrc);
  const errors = extractErrors(manifestSrc);

  let md = `# Lamdera Starter Kit — LLM Agent Guide

> Generated from \`src/Agent/Manifest.elm\`. API v${apiVersion} (manifest v${manifestVersion}).
> All endpoints are \`POST /_r/<name>\` with \`Content-Type: application/json\`. Always use \`curl\`, never WebFetch.

---

## 1. Secure Device Authorization Loop

1. **Request a device code** (no auth required):
   \`\`\`bash
   curl -s -X POST "http://localhost:8000/_r/agentRequestAuth" \\
     -H "Content-Type: application/json" \\
     -d '{"agent_name": "Claude Agent", "agent_emoji": "🤖"}'
   \`\`\`
   Response contains:
   - \`device_code\`: **KEEP SECRET**. Never place it in a URL or share it with anyone.
   - \`user_code\`: Human-verifiable code (e.g. \`K7M2-P9QX\`).
   - \`authorization_url\`: Link containing only \`user_code\` (\`/authorize?code=K7M2-P9QX\`).
   - \`expires_in\` (seconds) and \`poll_interval\` (seconds).

2. **Ask the human to approve**:
   Present \`authorization_url\` and \`user_code\` so the human can verify the code matches before clicking **Authorize**.

3. **Poll for the bearer token** (honour \`poll_interval\`, polling faster than 3s returns \`slow_down\`):
   \`\`\`bash
   curl -s -X POST "http://localhost:8000/_r/agentPollAuth" \\
     -H "Content-Type: application/json" \\
     -d '{"device_code": "<your-secret-device-code>"}'
   \`\`\`
   - \`status: "pending"\` -> wait \`poll_interval\` seconds and retry.
   - \`status: "slow_down"\` -> wait at least \`poll_interval\` seconds before retrying.
   - \`status: "approved"\` -> response includes \`token\` (\`lsk_<id>_<secret>\`). **Single-use**: the pending record is deleted immediately on pickup.
   - \`status: "denied"\` or \`"expired"\` -> stop polling.

---

## 2. Session Bootstrap & Work Loop

1. **One-call bootstrap** at the start of every session:
   \`\`\`bash
   curl -s -X POST "http://localhost:8000/_r/agentBoot" \\
     -H "Content-Type: application/json" \\
     -H "Authorization: Bearer lsk_<id>_<secret>" \\
     -d '{}'
   \`\`\`
   Check \`api_version\` and \`manifest_version\`. If they changed since your last session, re-fetch \`POST /_r/agentGuide\`.

2. **Mutate demo notes atomically** with an \`idempotency_key\`:
   \`\`\`bash
   curl -s -X POST "http://localhost:8000/_r/agentApply" \\
     -H "Content-Type: application/json" \\
     -H "Authorization: Bearer lsk_<id>_<secret>" \\
     -d '{
       "idempotency_key": "note-batch-001",
       "ops": [
         {"op": "create_note", "tmp_id": "n1", "title": "Hello", "body": "Created via agentApply"},
         {"op": "update_note", "id": "tmp:n1", "body": "Updated in the same atomic batch"}
       ]
     }'
   \`\`\`

---

## 3. Endpoints Catalog

| Endpoint | URL | Description |
|----------|-----|-------------|
`;

  for (const ep of endpoints) {
    md += `| \`${ep.name}\` | \`POST /_r/${ep.name}\` | ${ep.description} |\n`;
  }

  md += `
---

## 4. Operations Vocabulary (\`agentApply\`)

All operations in \`ops\` execute atomically (max 50 ops per batch). Any failure rolls back the whole batch.

`;

  for (const op of ops) {
    md += `- **\`${op.name}\`**: ${op.description}\n`;
  }

  md += `
---

## 5. Error Codes

| Code | Meaning |
|------|---------|
`;

  for (const err of errors) {
    md += `| \`${err.code}\` | ${err.description} |\n`;
  }

  md += `
---

## 6. Changelog

`;

  for (const c of changelog) {
    md += `- **v${c.ver}** (${c.when}): ${c.what}\n`;
  }

  return md;
}

function escapeForElmMultilineString(str) {
  return str
    .replace(/\\/g, '\\\\')
    .replace(/"""/g, '""\\"');
}

function generateElmGuideModule(guideText) {
  const escaped = escapeForElmMultilineString(guideText);
  return `module Agent.GuideText exposing (guideText)

{-| Auto-generated by scripts/node/generate-llm-guide.js. Do not edit by hand.
-}


guideText : String
guideText =
    """${escaped}"""
`;
}

function generateLlmsTxt() {
  return `# Lamdera Starter Kit

> A Lamdera (Elm) web application template with a self-describing JSON RPC API and secure RFC 8628 device authorization for LLM agents. Pages are a JavaScript app; agents should use the JSON RPC API via curl.

## Docs

- [Full Agent Guide](/llms-full.txt): complete device auth flow, bootstrap, endpoints, ops vocabulary, and error codes.
- [Agent Guide (Markdown)](/llm_guide.md): same full guide at the legacy path.
- [Agent Guide (RPC)](/_r/agentGuide): POST {} with Content-Type: application/json (no auth required; bypasses CDN/WebFetch proxies).
`;
}

const md = generateGuide();
const llmsTxt = generateLlmsTxt();

for (const [targetPath, content] of [
  [OUT_MD, md],
  [OUT_LLMS_FULL, md],
  [OUT_LLMS_TXT, llmsTxt],
  [OUT_WELL_KNOWN, llmsTxt],
]) {
  fs.mkdirSync(path.dirname(targetPath), { recursive: true });
  fs.writeFileSync(targetPath, content, 'utf8');
  console.log(`Generated ${targetPath} (${content.length} bytes)`);
}

fs.mkdirSync(path.dirname(OUT_ELM), { recursive: true });
const elmModule = generateElmGuideModule(md);
fs.writeFileSync(OUT_ELM, elmModule, 'utf8');
console.log(`Generated ${OUT_ELM} (${elmModule.length} bytes)`);
