#!/usr/bin/env python3
"""Search and maintain the local Palworld modding knowledge base.

The JSONL file is the reviewable source of truth. The SQLite database is a
generated FTS5 index containing both curated conclusions and chunks of the
historical source records. Only Python's standard library is required.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import sys
from datetime import datetime, timezone
from typing import Any, Iterable, Sequence


ROOT = Path(__file__).resolve().parent.parent
KNOWLEDGE_DIR = ROOT / "Knowledge"
ENTRIES_PATH = KNOWLEDGE_DIR / "entries.jsonl"
MANIFEST_PATH = KNOWLEDGE_DIR / "source_manifest.json"
DB_PATH = KNOWLEDGE_DIR / "palworld_modding.sqlite3"

OUTCOMES = {"pass", "fail", "partial", "unknown", "crash", "reference"}
STATES = {"active", "investigate", "do_not_retry", "superseded", "reference"}
CONFIDENCE = {"high", "medium", "low"}
REQUIRED_FIELDS = {
    "id",
    "kind",
    "area",
    "outcome",
    "state",
    "confidence",
    "observed_at",
    "title",
    "symptom",
    "attempt",
    "result",
    "mechanism",
    "lesson",
    "retry_condition",
    "tags",
    "assets",
    "files",
    "log_events",
    "source_refs",
}
LIST_FIELDS = {"tags", "assets", "files", "log_events", "source_refs", "supersedes"}


def configure_console() -> None:
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if reconfigure:
            reconfigure(encoding="utf-8", errors="replace")


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def compact_json(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def validate_record(record: dict[str, Any]) -> dict[str, Any]:
    missing = sorted(REQUIRED_FIELDS - record.keys())
    if missing:
        raise ValueError(f"record {record.get('id', '<no-id>')} missing: {', '.join(missing)}")

    normalized = dict(record)
    normalized.setdefault("game_build", "")
    normalized.setdefault("mod_version", "")
    normalized.setdefault("supersedes", [])
    normalized.setdefault("created_at", normalized.get("observed_at", ""))
    normalized.setdefault("updated_at", normalized.get("observed_at", ""))

    if not re.fullmatch(r"[a-z0-9][a-z0-9._-]{2,127}", str(normalized["id"])):
        raise ValueError(f"invalid id: {normalized['id']!r}")
    if normalized["outcome"] not in OUTCOMES:
        raise ValueError(f"invalid outcome for {normalized['id']}: {normalized['outcome']}")
    if normalized["state"] not in STATES:
        raise ValueError(f"invalid state for {normalized['id']}: {normalized['state']}")
    if normalized["confidence"] not in CONFIDENCE:
        raise ValueError(f"invalid confidence for {normalized['id']}: {normalized['confidence']}")

    for field in LIST_FIELDS:
        value = normalized.get(field, [])
        if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
            raise ValueError(f"{field} must be a string list for {normalized['id']}")
        normalized[field] = value

    for field in REQUIRED_FIELDS - LIST_FIELDS:
        if not isinstance(normalized[field], str):
            raise ValueError(f"{field} must be a string for {normalized['id']}")

    return normalized


def load_entries() -> list[dict[str, Any]]:
    if not ENTRIES_PATH.exists():
        raise FileNotFoundError(f"missing canonical data: {ENTRIES_PATH}")
    records: list[dict[str, Any]] = []
    seen: set[str] = set()
    with ENTRIES_PATH.open("r", encoding="utf-8-sig") as handle:
        for line_no, raw_line in enumerate(handle, 1):
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            try:
                parsed = json.loads(line)
            except json.JSONDecodeError as exc:
                raise ValueError(f"{ENTRIES_PATH}:{line_no}: {exc}") from exc
            if not isinstance(parsed, dict):
                raise ValueError(f"{ENTRIES_PATH}:{line_no}: expected JSON object")
            record = validate_record(parsed)
            if record["id"] in seen:
                raise ValueError(f"duplicate id at {ENTRIES_PATH}:{line_no}: {record['id']}")
            seen.add(record["id"])
            records.append(record)
    return records


def load_manifest() -> dict[str, Any]:
    with MANIFEST_PATH.open("r", encoding="utf-8-sig") as handle:
        manifest = json.load(handle)
    if not isinstance(manifest.get("sources"), list):
        raise ValueError("source_manifest.json requires a sources list")
    return manifest


def decode_text(data: bytes) -> str | None:
    if b"\x00" in data[:4096] and not (data.startswith(b"\xff\xfe") or data.startswith(b"\xfe\xff")):
        return None
    for encoding in ("utf-8-sig", "utf-16", "cp949"):
        try:
            return data.decode(encoding)
        except UnicodeDecodeError:
            continue
    return data.decode("utf-8", errors="replace")


def split_long_text(text: str, max_chars: int = 8000) -> list[str]:
    if len(text) <= max_chars:
        return [text]
    lines = text.splitlines()
    if len(lines) <= 1:
        return [text[index : index + max_chars] for index in range(0, len(text), max_chars)]
    chunks: list[str] = []
    current: list[str] = []
    current_size = 0
    for line in lines:
        line_size = len(line) + 1
        if current and current_size + line_size > max_chars:
            chunks.append("\n".join(current))
            current = []
            current_size = 0
        if line_size > max_chars:
            if current:
                chunks.append("\n".join(current))
                current = []
                current_size = 0
            chunks.extend(line[index : index + max_chars] for index in range(0, len(line), max_chars))
        else:
            current.append(line)
            current_size += line_size
    if current:
        chunks.append("\n".join(current))
    return chunks


def markdown_chunks(text: str) -> list[tuple[str, str]]:
    sections: list[tuple[str, list[str]]] = []
    heading = "document"
    body: list[str] = []
    for line in text.splitlines():
        if re.match(r"^#{1,6}\s+", line):
            if body:
                sections.append((heading, body))
            heading = re.sub(r"^#{1,6}\s+", "", line).strip()
            body = []
        else:
            body.append(line)
    if body or not sections:
        sections.append((heading, body))

    chunks: list[tuple[str, str]] = []
    for section_heading, section_lines in sections:
        content = "\n".join(section_lines).strip()
        if not content:
            continue
        for index, part in enumerate(split_long_text(content)):
            suffix = f" [{index + 1}]" if len(content) > 8000 else ""
            chunks.append((section_heading + suffix, part))
    return chunks


def line_chunks(text: str, lines_per_chunk: int = 140, overlap: int = 10) -> list[tuple[str, str]]:
    lines = text.splitlines()
    if not lines:
        return []
    if len(lines) == 1:
        return [(f"chars {index + 1}-{min(index + 8000, len(text))}", part)
                for index, part in zip(range(0, len(text), 8000), split_long_text(text))]
    result: list[tuple[str, str]] = []
    start = 0
    while start < len(lines):
        end = min(start + lines_per_chunk, len(lines))
        result.append((f"lines {start + 1}-{end}", "\n".join(lines[start:end])))
        if end == len(lines):
            break
        start = max(start + 1, end - overlap)
    return result


def make_chunks(path: Path, text: str) -> list[tuple[str, str]]:
    if path.suffix.lower() in {".md", ".markdown"}:
        return markdown_chunks(text)
    return line_chunks(text)


def create_schema(connection: sqlite3.Connection) -> None:
    connection.executescript(
        """
        PRAGMA journal_mode=OFF;
        PRAGMA synchronous=OFF;
        PRAGMA temp_store=MEMORY;

        CREATE TABLE meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            area TEXT NOT NULL,
            outcome TEXT NOT NULL,
            state TEXT NOT NULL,
            confidence TEXT NOT NULL,
            observed_at TEXT NOT NULL,
            game_build TEXT NOT NULL,
            mod_version TEXT NOT NULL,
            title TEXT NOT NULL,
            symptom TEXT NOT NULL,
            attempt TEXT NOT NULL,
            result TEXT NOT NULL,
            mechanism TEXT NOT NULL,
            lesson TEXT NOT NULL,
            retry_condition TEXT NOT NULL,
            tags_json TEXT NOT NULL,
            assets_json TEXT NOT NULL,
            files_json TEXT NOT NULL,
            log_events_json TEXT NOT NULL,
            source_refs_json TEXT NOT NULL,
            supersedes_json TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            record_json TEXT NOT NULL
        );

        CREATE VIRTUAL TABLE entry_fts USING fts5(
            entry_id UNINDEXED,
            title,
            symptom,
            attempt,
            result,
            mechanism,
            lesson,
            retry_condition,
            tags,
            assets,
            files,
            log_events,
            tokenize="unicode61 remove_diacritics 2 tokenchars '_'"
        );

        CREATE TABLE source_documents (
            path TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            sha256 TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            modified_utc TEXT NOT NULL,
            chunk_count INTEGER NOT NULL
        );

        CREATE VIRTUAL TABLE source_fts USING fts5(
            doc_path UNINDEXED,
            category UNINDEXED,
            heading,
            content,
            tokenize="unicode61 remove_diacritics 2 tokenchars '_'"
        );
        """
    )


def insert_entries(connection: sqlite3.Connection, records: Sequence[dict[str, Any]]) -> None:
    for record in records:
        connection.execute(
            """
            INSERT INTO entries VALUES (
                :id, :kind, :area, :outcome, :state, :confidence, :observed_at,
                :game_build, :mod_version, :title, :symptom, :attempt, :result,
                :mechanism, :lesson, :retry_condition, :tags_json, :assets_json,
                :files_json, :log_events_json, :source_refs_json, :supersedes_json,
                :created_at, :updated_at, :record_json
            )
            """,
            {
                **record,
                "tags_json": compact_json(record["tags"]),
                "assets_json": compact_json(record["assets"]),
                "files_json": compact_json(record["files"]),
                "log_events_json": compact_json(record["log_events"]),
                "source_refs_json": compact_json(record["source_refs"]),
                "supersedes_json": compact_json(record["supersedes"]),
                "record_json": compact_json(record),
            },
        )
        connection.execute(
            "INSERT INTO entry_fts VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                record["id"],
                record["title"],
                record["symptom"],
                record["attempt"],
                record["result"],
                record["mechanism"],
                record["lesson"],
                record["retry_condition"],
                " ".join(record["tags"]),
                " ".join(record["assets"]),
                " ".join(record["files"]),
                " ".join(record["log_events"]),
            ),
        )


def iter_source_paths(manifest: dict[str, Any]) -> Iterable[tuple[Path, str, str]]:
    seen: set[str] = set()
    for source in manifest["sources"]:
        pattern = source.get("glob")
        explicit_path = source.get("path")
        category = source.get("category", "uncategorized")
        if explicit_path:
            path = Path(explicit_path)
            if not path.is_file():
                continue
            display_path = path.as_posix()
            key = display_path.casefold()
            if key not in seen:
                seen.add(key)
                yield path, category, display_path
            continue
        if not pattern:
            continue
        for path in sorted(ROOT.glob(pattern)):
            if not path.is_file():
                continue
            relative = path.relative_to(ROOT).as_posix()
            key = relative.casefold()
            if key in seen:
                continue
            seen.add(key)
            yield path, category, relative


def insert_sources(connection: sqlite3.Connection, manifest: dict[str, Any]) -> tuple[int, int, int, int]:
    max_bytes = int(manifest.get("max_file_bytes", 2 * 1024 * 1024))
    document_count = 0
    chunk_count = 0
    total_bytes = 0
    skipped = 0
    for path, category, display_path in iter_source_paths(manifest):
        size = path.stat().st_size
        if size > max_bytes:
            skipped += 1
            continue
        data = path.read_bytes()
        text = decode_text(data)
        if text is None:
            skipped += 1
            continue
        chunks = make_chunks(path, text)
        modified = datetime.fromtimestamp(path.stat().st_mtime, timezone.utc).replace(microsecond=0).isoformat()
        connection.execute(
            "INSERT INTO source_documents VALUES (?,?,?,?,?,?)",
            (display_path, category, hashlib.sha256(data).hexdigest(), size, modified, len(chunks)),
        )
        for heading, content in chunks:
            connection.execute(
                "INSERT INTO source_fts VALUES (?,?,?,?)",
                (display_path, category, heading, content),
            )
        document_count += 1
        chunk_count += len(chunks)
        total_bytes += size
    return document_count, chunk_count, total_bytes, skipped


def rebuild_database(verbose: bool = True) -> None:
    KNOWLEDGE_DIR.mkdir(parents=True, exist_ok=True)
    records = load_entries()
    manifest = load_manifest()
    temporary = DB_PATH.with_suffix(DB_PATH.suffix + ".tmp")
    if temporary.exists():
        temporary.unlink()
    connection = sqlite3.connect(temporary)
    try:
        create_schema(connection)
        insert_entries(connection, records)
        documents, chunks, source_bytes, skipped = insert_sources(connection, manifest)
        metadata = {
            "schema_version": "1",
            "built_at_utc": utc_now(),
            "entry_count": str(len(records)),
            "source_document_count": str(documents),
            "source_chunk_count": str(chunks),
            "source_bytes": str(source_bytes),
            "skipped_source_count": str(skipped),
        }
        connection.executemany("INSERT INTO meta VALUES (?,?)", metadata.items())
        connection.commit()
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        if integrity != "ok":
            raise RuntimeError(f"SQLite integrity check failed: {integrity}")
    finally:
        connection.close()
    os.replace(temporary, DB_PATH)
    if verbose:
        print(
            f"REBUILT entries={len(records)} sources={documents} chunks={chunks} "
            f"source_bytes={source_bytes} skipped={skipped} db={DB_PATH.relative_to(ROOT)}"
        )


def ensure_database() -> None:
    if not DB_PATH.exists():
        rebuild_database(verbose=False)
        return
    database_mtime = DB_PATH.stat().st_mtime
    if ENTRIES_PATH.stat().st_mtime > database_mtime or MANIFEST_PATH.stat().st_mtime > database_mtime:
        rebuild_database(verbose=False)
        return
    manifest = load_manifest()
    if any(path.stat().st_mtime > database_mtime for path, _category, _display in iter_source_paths(manifest)):
        rebuild_database(verbose=False)


def connect_database() -> sqlite3.Connection:
    ensure_database()
    connection = sqlite3.connect(DB_PATH)
    connection.row_factory = sqlite3.Row
    return connection


def query_tokens(query: str) -> list[str]:
    tokens = re.findall(r"[0-9A-Za-z_]+|[가-힣]+|[\u3040-\u30ff]+|[\u4e00-\u9fff]+", query)
    unique: list[str] = []
    seen: set[str] = set()
    for token in tokens:
        folded = token.casefold()
        if len(token) == 1 and not token.isdigit():
            continue
        if folded not in seen:
            seen.add(folded)
            unique.append(token)
    return unique


def fts_expressions(query: str) -> tuple[str, str]:
    tokens = query_tokens(query)
    if not tokens:
        raise ValueError("query contains no searchable tokens")
    quoted = [f'"{token.replace(chr(34), chr(34) * 2)}"*' for token in tokens]
    return " AND ".join(quoted), " OR ".join(quoted)


def search_entries(
    connection: sqlite3.Connection,
    expression: str,
    limit: int,
    area: str | None,
    outcome: str | None,
    state: str | None,
) -> list[sqlite3.Row]:
    conditions = ["entry_fts MATCH ?"]
    parameters: list[Any] = [expression]
    if area:
        conditions.append("e.area LIKE ?")
        parameters.append(area + "%")
    if outcome:
        conditions.append("e.outcome = ?")
        parameters.append(outcome)
    if state:
        conditions.append("e.state = ?")
        parameters.append(state)
    parameters.append(limit)
    return connection.execute(
        f"""
        SELECT e.*, bm25(entry_fts, 0.0, 7.0, 4.0, 3.0, 4.0, 3.0, 6.0, 5.0, 2.0, 2.0, 1.0, 2.0) AS score
        FROM entry_fts
        JOIN entries e ON e.id = entry_fts.entry_id
        WHERE {' AND '.join(conditions)}
        ORDER BY score, e.observed_at DESC
        LIMIT ?
        """,
        parameters,
    ).fetchall()


def search_sources(
    connection: sqlite3.Connection,
    expression: str,
    limit: int,
    category: str | None,
) -> list[sqlite3.Row]:
    category_clause = " AND category = ?" if category else ""
    parameters: list[Any] = [expression]
    if category:
        parameters.append(category)
    parameters.append(limit)
    return connection.execute(
        f"""
        SELECT doc_path, category, heading,
               snippet(source_fts, 3, '<<', '>>', ' … ', 36) AS excerpt,
               bm25(source_fts, 0.0, 0.0, 2.0, 1.0) AS score
        FROM source_fts
        WHERE source_fts MATCH ?{category_clause}
        ORDER BY score
        LIMIT ?
        """,
        parameters,
    ).fetchall()


def print_entry_result(row: sqlite3.Row) -> None:
    print(f"[{row['outcome'].upper()}][{row['state']}][{row['confidence']}] {row['id']}")
    print(f"  {row['title']}")
    if row["symptom"]:
        print(f"  symptom: {row['symptom']}")
    print(f"  lesson: {row['lesson']}")
    if row["retry_condition"]:
        print(f"  retry: {row['retry_condition']}")
    refs = json.loads(row["source_refs_json"])
    if refs:
        print(f"  source: {refs[0]}")


def command_search(args: argparse.Namespace) -> int:
    if args.outcome and args.outcome not in OUTCOMES:
        raise ValueError(f"invalid outcome: {args.outcome}")
    if args.state and args.state not in STATES:
        raise ValueError(f"invalid state: {args.state}")
    strict, relaxed = fts_expressions(args.query)
    source_rows: list[sqlite3.Row] = []
    with connect_database() as connection:
        rows = search_entries(connection, strict, args.limit, args.area, args.outcome, args.state)
        relaxed_match = False
        if not rows and relaxed != strict:
            rows = search_entries(connection, relaxed, args.limit, args.area, args.outcome, args.state)
            relaxed_match = bool(rows)
        print(f"CURATED_MATCHES count={len(rows)} relaxed={str(relaxed_match).lower()}")
        for index, row in enumerate(rows):
            if index:
                print()
            print_entry_result(row)

        if args.sources:
            source_rows = search_sources(connection, strict, args.source_limit, args.source_category)
            source_relaxed = False
            if not source_rows and relaxed != strict:
                source_rows = search_sources(connection, relaxed, args.source_limit, args.source_category)
                source_relaxed = bool(source_rows)
            print(f"\nSOURCE_MATCHES count={len(source_rows)} relaxed={str(source_relaxed).lower()}")
            for row in source_rows:
                excerpt = re.sub(r"\s+", " ", row["excerpt"] or "").strip()
                print(f"- {row['doc_path']} :: {row['heading']} [{row['category']}]")
                print(f"  {excerpt}")
    return 0 if rows or source_rows else 1


def command_show(args: argparse.Namespace) -> int:
    with connect_database() as connection:
        row = connection.execute("SELECT record_json FROM entries WHERE id = ?", (args.id,)).fetchone()
        if row is None:
            print(f"NOT_FOUND id={args.id}", file=sys.stderr)
            return 1
        print(json.dumps(json.loads(row["record_json"]), ensure_ascii=False, indent=2, sort_keys=True))
    return 0


def command_list(args: argparse.Namespace) -> int:
    conditions: list[str] = []
    parameters: list[Any] = []
    for field in ("area", "outcome", "state"):
        value = getattr(args, field)
        if value:
            if field == "area":
                conditions.append("area LIKE ?")
                parameters.append(value + "%")
            else:
                conditions.append(f"{field} = ?")
                parameters.append(value)
    where = " WHERE " + " AND ".join(conditions) if conditions else ""
    parameters.append(args.limit)
    with connect_database() as connection:
        rows = connection.execute(
            f"SELECT id, outcome, state, confidence, observed_at, area, title FROM entries{where} "
            "ORDER BY observed_at DESC, id LIMIT ?",
            parameters,
        ).fetchall()
    for row in rows:
        print(
            f"[{row['outcome'].upper()}][{row['state']}] {row['id']} | "
            f"{row['area']} | {row['title']}"
        )
    print(f"LIST count={len(rows)}")
    return 0


def read_new_records(args: argparse.Namespace) -> list[dict[str, Any]]:
    if args.file:
        payload = json.loads(Path(args.file).read_text(encoding="utf-8-sig"))
    elif args.json:
        payload = json.loads(args.json)
    else:
        payload = json.load(sys.stdin)
    raw_records = payload if isinstance(payload, list) else [payload]
    if not all(isinstance(item, dict) for item in raw_records):
        raise ValueError("record payload must be an object or object list")
    return [validate_record(item) for item in raw_records]


def command_record(args: argparse.Namespace) -> int:
    existing = load_entries()
    incoming = read_new_records(args)
    positions = {record["id"]: index for index, record in enumerate(existing)}
    for record in incoming:
        record["updated_at"] = utc_now()
        if record["id"] in positions:
            if not args.replace:
                raise ValueError(f"id already exists (use --replace): {record['id']}")
            existing[positions[record["id"]]] = record
        else:
            positions[record["id"]] = len(existing)
            existing.append(record)

    temporary = ENTRIES_PATH.with_suffix(".jsonl.tmp")
    with temporary.open("w", encoding="utf-8", newline="\n") as handle:
        for record in existing:
            handle.write(compact_json(record) + "\n")
    os.replace(temporary, ENTRIES_PATH)
    print(f"RECORDED count={len(incoming)} replace={str(args.replace).lower()}")
    if not args.no_rebuild:
        rebuild_database()
    return 0


def command_template(_args: argparse.Namespace) -> int:
    template = {
        "id": "palmod-yyyyMMdd-short-slug",
        "kind": "attempt",
        "area": "missile.salvo",
        "outcome": "unknown",
        "state": "investigate",
        "confidence": "medium",
        "observed_at": datetime.now().astimezone().replace(microsecond=0).isoformat(),
        "game_build": "",
        "mod_version": "",
        "title": "",
        "symptom": "",
        "attempt": "",
        "result": "",
        "mechanism": "",
        "lesson": "",
        "retry_condition": "",
        "tags": [],
        "assets": [],
        "files": [],
        "log_events": [],
        "source_refs": [],
        "supersedes": [],
    }
    print(json.dumps(template, ensure_ascii=False, indent=2))
    return 0


def command_stats(_args: argparse.Namespace) -> int:
    with connect_database() as connection:
        meta = dict(connection.execute("SELECT key, value FROM meta").fetchall())
        outcomes = connection.execute(
            "SELECT outcome, COUNT(*) AS count FROM entries GROUP BY outcome ORDER BY outcome"
        ).fetchall()
        states = connection.execute(
            "SELECT state, COUNT(*) AS count FROM entries GROUP BY state ORDER BY state"
        ).fetchall()
    print("KNOWLEDGE_DB")
    for key in sorted(meta):
        print(f"  {key}={meta[key]}")
    print("  outcomes=" + ",".join(f"{row['outcome']}:{row['count']}" for row in outcomes))
    print("  states=" + ",".join(f"{row['state']}:{row['count']}" for row in states))
    print(f"  db_bytes={DB_PATH.stat().st_size}")
    return 0


def command_doctor(_args: argparse.Namespace) -> int:
    records = load_entries()
    load_manifest()
    ensure_database()
    with connect_database() as connection:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        indexed_entries = connection.execute("SELECT COUNT(*) FROM entries").fetchone()[0]
        documents = connection.execute("SELECT COUNT(*) FROM source_documents").fetchone()[0]
    canonical_ids = {record["id"] for record in records}
    missing_refs: list[str] = []
    for record in records:
        for source_ref in record["source_refs"]:
            source_path = source_ref.split("#", 1)[0]
            candidate = Path(source_path)
            if not candidate.is_absolute():
                candidate = ROOT / candidate
            if not candidate.exists():
                missing_refs.append(f"{record['id']}:{source_path}")
    status = (
        "PASS"
        if integrity == "ok" and indexed_entries == len(canonical_ids) and not missing_refs
        else "FAIL"
    )
    print(
        f"DOCTOR {status} integrity={integrity} canonical_entries={len(canonical_ids)} "
        f"indexed_entries={indexed_entries} source_documents={documents} "
        f"missing_source_refs={len(missing_refs)}"
    )
    for missing_ref in missing_refs[:20]:
        print(f"  MISSING_SOURCE_REF {missing_ref}")
    return 0 if status == "PASS" else 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Palworld modding attempt knowledge base")
    subparsers = parser.add_subparsers(dest="command", required=True)

    search = subparsers.add_parser("search", help="search curated conclusions; optionally search source chunks")
    search.add_argument("query")
    search.add_argument("--area")
    search.add_argument("--outcome", choices=sorted(OUTCOMES))
    search.add_argument("--state", choices=sorted(STATES))
    search.add_argument("--limit", type=int, default=8)
    search.add_argument("--sources", action="store_true", help="also return matching original-record chunks")
    search.add_argument("--source-limit", type=int, default=8)
    search.add_argument("--source-category", help="limit original-record chunks to one indexed category")
    search.set_defaults(function=command_search)

    show = subparsers.add_parser("show", help="show one canonical record as JSON")
    show.add_argument("id")
    show.set_defaults(function=command_show)

    listing = subparsers.add_parser("list", help="list records without full-text search")
    listing.add_argument("--area")
    listing.add_argument("--outcome", choices=sorted(OUTCOMES))
    listing.add_argument("--state", choices=sorted(STATES))
    listing.add_argument("--limit", type=int, default=100)
    listing.set_defaults(function=command_list)

    record = subparsers.add_parser("record", help="append or replace canonical JSON records")
    source = record.add_mutually_exclusive_group()
    source.add_argument("--file")
    source.add_argument("--json")
    record.add_argument("--replace", action="store_true")
    record.add_argument("--no-rebuild", action="store_true")
    record.set_defaults(function=command_record)

    template = subparsers.add_parser("template", help="print a new-record JSON template")
    template.set_defaults(function=command_template)

    rebuild = subparsers.add_parser("rebuild", help="rebuild the SQLite FTS index")
    rebuild.set_defaults(function=lambda _args: (rebuild_database() or 0))

    stats = subparsers.add_parser("stats", help="show database counts")
    stats.set_defaults(function=command_stats)

    doctor = subparsers.add_parser("doctor", help="validate canonical data and SQLite integrity")
    doctor.set_defaults(function=command_doctor)
    return parser


def main() -> int:
    configure_console()
    parser = build_parser()
    args = parser.parse_args()
    try:
        return int(args.function(args))
    except (OSError, ValueError, sqlite3.Error, RuntimeError) as exc:
        print(f"ERROR {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
