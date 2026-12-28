#!/usr/bin/env python3
"""Restore an Elasticsearch index from es_dump.py output.

The target index is deleted and recreated from the dump metadata.
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.request


def request(method, url, body=None, content_type="application/json", allow_404=False):
    data = None
    if body is not None:
        if isinstance(body, str):
            data = body.encode("utf-8")
        else:
            data = json.dumps(body, ensure_ascii=False).encode("utf-8")

    req = urllib.request.Request(url, data=data, method=method)
    if data is not None:
        req.add_header("Content-Type", content_type)

    try:
        with urllib.request.urlopen(req, timeout=120) as response:
            raw = response.read()
            return json.loads(raw.decode("utf-8")) if raw else {}
    except urllib.error.HTTPError as error:
        if allow_404 and error.code == 404:
            return None
        detail = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"{method} {url} failed with {error.code}: {detail}") from error


def send_bulk(base_url, index, lines):
    if not lines:
        return

    body = "".join(lines)
    result = request(
        "POST",
        f"{base_url}/_bulk",
        body,
        content_type="application/x-ndjson",
    )
    if result.get("errors"):
        failed = [
            item
            for item in result.get("items", [])
            if "error" in item.get("index", {})
        ]
        raise RuntimeError(
            f"bulk indexing failed for {len(failed)} documents: "
            f"{json.dumps(failed[:3], ensure_ascii=False)}"
        )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", required=True)
    parser.add_argument("--index", default="notes")
    parser.add_argument("--input-dir", required=True)
    args = parser.parse_args()

    base_url = args.url.rstrip("/")
    index = args.index
    metadata_path = os.path.join(args.input_dir, "index.json")
    documents_path = os.path.join(args.input_dir, "documents.jsonl")

    if not os.path.isfile(metadata_path) or not os.path.isfile(documents_path):
        print(
            f"ERROR: dump files not found in {args.input_dir}. "
            "Run dump-prod-es first.",
            file=sys.stderr,
        )
        return 1

    with open(metadata_path, encoding="utf-8") as metadata_file:
        metadata = json.load(metadata_file)

    existing = request("DELETE", f"{base_url}/{index}", allow_404=True)
    if existing is not None:
        print(f"Deleted existing index {index}")
    else:
        print(f"No existing index {index}")

    request("PUT", f"{base_url}/{index}", metadata)
    print(f"Created index {index} from dump metadata")

    batch_lines = []
    batch_documents = 0
    expected_count = 0

    with open(documents_path, encoding="utf-8") as documents_file:
        for line in documents_file:
            line = line.strip()
            if not line:
                continue

            document = json.loads(line)
            batch_lines.append(
                json.dumps(
                    {"index": {"_index": index, "_id": document["_id"]}},
                    ensure_ascii=False,
                )
                + "\n"
            )
            batch_lines.append(
                json.dumps(document["_source"], ensure_ascii=False) + "\n"
            )
            batch_documents += 1
            expected_count += 1

            if batch_documents >= 500:
                send_bulk(base_url, index, batch_lines)
                print(f"Indexed {expected_count} documents")
                batch_lines = []
                batch_documents = 0

    if batch_lines:
        send_bulk(base_url, index, batch_lines)
        print(f"Indexed {expected_count} documents")

    request("POST", f"{base_url}/{index}/_refresh", allow_404=False)

    count_response = request("GET", f"{base_url}/{index}/_count")
    actual_count = count_response.get("count", 0)
    if actual_count != expected_count:
        print(
            f"ERROR: restored {actual_count} documents but the dump has {expected_count}.",
            file=sys.stderr,
        )
        return 1

    print(f"Restored {actual_count} documents into {index}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
