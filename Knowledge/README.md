# Palworld Modding Knowledge Base

Purpose: retrieve prior symptoms, attempts, outcomes, and retry conditions without reading all historical documents or logs.

## Retrieval order

1. Search curated conclusions first:

   `Tools\ModKnowledge.cmd search "<symptom> <asset-or-function>"`

2. Only when the conclusion card is insufficient, include matching original-record chunks:

   `Tools\ModKnowledge.cmd search "<exact error or path>" --sources`

3. Inspect one full card when needed:

   `Tools\ModKnowledge.cmd show <record-id>`

Useful filters: `--area missile.salvo`, `--outcome fail`, and `--state do_not_retry`.
For an exact current UE4SS event, add `--sources --source-category current-runtime-log`.

## Storage model

- `entries.jsonl`: canonical, compact, reviewable conclusion cards. One JSON object per line.
- `source_manifest.json`: original records included in full-text indexing.
- `snapshots/`: compact summaries of otherwise mutable/external session data.
- `palworld_modding.sqlite3`: generated SQLite FTS5 index. Search this; do not read it wholesale.

The index contains two tiers. Curated cards are returned by default. `--sources` searches chunked historical Markdown, logs, JSON asset dumps, validation records, and build response files.

The mutable live `UE4SS.log` is indexed as a current source. When a game restart replaces it, preserve the prior run's hash and conclusions in a new `snapshots/` file before rebuilding; never overwrite an older session snapshot.

## Recording a new attempt

Generate a skeleton with `Tools\ModKnowledge.cmd template`. Fill only observed facts. Keep `unknown` distinct from `fail`, record exact asset/function/error identifiers, and state the condition that would justify a retry. Then run:

`Tools\ModKnowledge.cmd record --file <record.json>`

Use `--replace` only to update the same record ID. The command validates the record and rebuilds the index. Check integrity with `Tools\ModKnowledge.cmd doctor`.

Current files and current-game observations always outrank historical cards. A historical `pass` is not proof that the present build is complete.
