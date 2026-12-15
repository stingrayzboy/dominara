#!/usr/bin/env python3
"""Parse public model listings and release metadata for scripts/ai-model.sh.

The shell script fetches with curl; this helper only reads saved files and never
contacts the network. Subcommands print tab-separated rows for Bash to format.
"""

import html
import json
import re
import sys


def fail(message, code=1):
    print(message, file=sys.stderr)
    raise SystemExit(code)


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as exc:
        fail(f"Could not read fetched metadata: {exc}")


def load_json(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return json.load(handle)
    except (OSError, ValueError) as exc:
        fail(f"Could not parse fetched metadata: {exc}")


def strip_html(text):
    text = re.sub(r"<[^>]+>", " ", text)
    return " ".join(html.unescape(text).split())


def ollama_list(path, limit):
    document = read_text(path)
    rows = []
    seen = set()
    for block in re.findall(r"<li\b[^>]*>(.*?)</li>", document, flags=re.S | re.I):
        found = re.search(r'href="/library/([A-Za-z0-9][A-Za-z0-9._-]*)"', block)
        if not found:
            continue
        name = found.group(1)
        if name in seen:
            continue
        seen.add(name)
        description = ""
        paragraph = re.search(r'<p\b[^>]*class="[^"]*break-words[^"]*"[^>]*>(.*?)</p>', block, flags=re.S | re.I)
        if not paragraph:
            paragraph = re.search(r"<p\b[^>]*>(.*?)</p>", block, flags=re.S | re.I)
        if paragraph:
            description = strip_html(paragraph.group(1))
        capabilities = []
        for value in re.findall(r'bg-indigo-50[^>]*>\s*([^<]+?)\s*</span>', block, flags=re.I):
            value = " ".join(html.unescape(value).split())
            if value and value not in capabilities:
                capabilities.append(value)
        sizes = []
        for value in re.findall(r'bg-\[#ddf4ff\][^>]*>\s*([^<]+?)\s*</span>', block, flags=re.I):
            value = " ".join(html.unescape(value).split())
            if value and value not in sizes:
                sizes.append(value)
        rows.append((name, description, ", ".join(capabilities), ", ".join(sizes)))
        if len(rows) >= limit:
            break
    for row in rows:
        print("\t".join(row))


def human_count(value):
    try:
        number = int(value)
    except (TypeError, ValueError):
        return "0"
    if number >= 1_000_000:
        return f"{number / 1_000_000:.1f}M"
    if number >= 1_000:
        return f"{number / 1_000:.1f}K"
    return str(number)


def hf_list(path, limit):
    data = load_json(path)
    if not isinstance(data, list):
        fail("Hugging Face search result was not a list")
    seen = set()
    count = 0
    for item in data:
        if not isinstance(item, dict):
            continue
        model_id = item.get("modelId") or item.get("id")
        if not isinstance(model_id, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*", model_id):
            continue
        if model_id in seen:
            continue
        seen.add(model_id)
        tags = item.get("tags") if isinstance(item.get("tags"), list) else []
        license_name = "unknown"
        for tag in tags:
            if isinstance(tag, str) and tag.startswith("license:"):
                license_name = tag.split(":", 1)[1]
                break
        pipeline = item.get("pipeline_tag") or "unknown"
        gated = item.get("gated")
        gated_text = "yes" if gated not in (None, False, "", "false", "no") else "no"
        print("\t".join((model_id, human_count(item.get("downloads")), str(license_name), str(pipeline), gated_text)))
        count += 1
        if count >= limit:
            break


def ollama_manifest(path, reference):
    manifest = load_json(path)
    if not isinstance(manifest, dict) or not isinstance(manifest.get("layers"), list):
        fail(f"Ollama registry returned an invalid manifest for {reference}")
    config = manifest.get("config")
    if not isinstance(config, dict) or not isinstance(config.get("size"), int):
        fail(f"Ollama registry manifest for {reference} has no config size")
    total = config["size"]
    for layer in manifest["layers"]:
        if not isinstance(layer, dict) or not isinstance(layer.get("size"), int):
            fail(f"Ollama registry manifest for {reference} has an invalid layer")
        total += layer["size"]
    digest = manifest.get("digest") or config.get("digest") or "unknown"
    print("\t".join((str(total), str(len(manifest["layers"])), str(digest))))


def hf_gated_text(gated):
    return "yes" if gated not in (None, False, "", "false", "no") else "no"


def hf_revision(path, repo):
    model = load_json(path)
    if not isinstance(model, dict):
        fail(f"Hugging Face returned invalid model metadata for {repo}")
    revision = model.get("sha")
    if not isinstance(revision, str) or not re.fullmatch(r"[0-9a-f]{40}", revision):
        fail(f"Hugging Face did not return a pinned commit for {repo}")
    print(revision)


def hf_resolve(model_path, tree_path, repo, requested_file):
    model = load_json(model_path)
    tree = load_json(tree_path)
    if not isinstance(model, dict):
        fail(f"Hugging Face returned invalid model metadata for {repo}")
    revision = model.get("sha")
    if not isinstance(revision, str) or not re.fullmatch(r"[0-9a-f]{40}", revision):
        fail(f"Hugging Face did not return a pinned commit for {repo}")
    license_name = "unknown"
    card = model.get("cardData")
    if isinstance(card, dict) and isinstance(card.get("license"), str):
        license_name = card["license"]
    else:
        for tag in model.get("tags") or []:
            if isinstance(tag, str) and tag.startswith("license:"):
                license_name = tag.split(":", 1)[1]
                break
    if not isinstance(tree, list):
        fail(f"Hugging Face returned an invalid file list for {repo}")

    files = []
    for item in tree:
        if not isinstance(item, dict):
            continue
        path = item.get("path")
        if not isinstance(path, str) or not path.lower().endswith(".gguf"):
            continue
        basename = path.rsplit("/", 1)[-1]
        lfs = item.get("lfs") if isinstance(item.get("lfs"), dict) else {}
        files.append(
            {
                "path": path,
                "basename": basename,
                "size": item.get("size"),
                "sha": lfs.get("oid"),
                "split": bool(re.search(r"-\d{5}-of-\d{5}\.gguf$", basename, flags=re.I)),
                "projector": "mmproj" in basename.lower(),
            }
        )

    if requested_file:
        if requested_file.startswith("/") or ".." in requested_file.split("/"):
            fail(f"That is not a safe GGUF path: {requested_file}")
        if not re.fullmatch(r"[A-Za-z0-9._/-]+", requested_file):
            fail(f"That is not a safe GGUF path: {requested_file}")
        matches = [entry for entry in files if entry["path"] == requested_file]
        if not matches:
            choices = [entry["path"] for entry in files if not entry["projector"] and not entry["split"]]
            hint = "; available: " + ", ".join(choices[:12]) if choices else ""
            fail(f"{requested_file} is not a GGUF file in {repo}{hint}")
        chosen = matches[0]
        if chosen["projector"]:
            fail(f"{requested_file} is a vision projector, not a model file")
        if chosen["split"]:
            fail(f"{requested_file} is one part of a split GGUF; choose a single-file quantization")
    else:
        candidates = [entry for entry in files if not entry["projector"] and not entry["split"]]
        if not candidates:
            fail(f"No single-file GGUF file was found in {repo}")
        q4 = [entry for entry in candidates if "q4_k_m" in entry["basename"].lower()]
        if q4:
            chosen = sorted(q4, key=lambda entry: (len(entry["basename"]), entry["path"].lower()))[0]
        elif len(candidates) == 1:
            chosen = candidates[0]
        else:
            choices = [entry["path"] for entry in candidates]
            fail(
                f"No Q4_K_M GGUF was found in {repo}; choose one by adding its file name: "
                + ", ".join(choices[:12])
            )

    size = chosen.get("size")
    checksum = chosen.get("sha")
    # The file name reaches a download URL, so an auto-chosen path must be as safe as one asked for.
    if (
        chosen["path"].startswith("/")
        or ".." in chosen["path"].split("/")
        or not re.fullmatch(r"[A-Za-z0-9._/-]+", chosen["path"])
    ):
        fail(f"That is not a safe GGUF path: {chosen['path']}")
    if not isinstance(size, int) or size <= 0:
        fail(f"{chosen['path']} has no usable size in the Hugging Face file list")
    if not isinstance(checksum, str) or not re.fullmatch(r"[0-9a-f]{64}", checksum):
        fail(f"{chosen['path']} has no LFS SHA-256 digest; refusing an unverifiable download")
    print(
        "\t".join(
            (
                chosen["path"],
                checksum,
                str(size),
                revision,
                license_name,
                hf_gated_text(model.get("gated")),
            )
        )
    )


def main(argv):
    if len(argv) < 3:
        fail("usage: ai-live.py SUBCOMMAND FILE ...", 2)
    command = argv[1]
    if command == "ollama-list":
        try:
            limit = int(argv[3]) if len(argv) > 3 else 20
        except ValueError:
            fail("invalid list limit", 2)
        ollama_list(argv[2], max(1, limit))
    elif command == "hf-list":
        try:
            limit = int(argv[3]) if len(argv) > 3 else 15
        except ValueError:
            fail("invalid list limit", 2)
        hf_list(argv[2], max(1, limit))
    elif command == "ollama-manifest":
        if len(argv) != 4:
            fail("usage: ai-live.py ollama-manifest FILE REFERENCE", 2)
        ollama_manifest(argv[2], argv[3])
    elif command == "hf-revision":
        if len(argv) != 4:
            fail("usage: ai-live.py hf-revision MODEL_JSON REPO", 2)
        hf_revision(argv[2], argv[3])
    elif command == "hf-resolve":
        if len(argv) not in (5, 6):
            fail("usage: ai-live.py hf-resolve MODEL_JSON TREE_JSON REPO [FILE]", 2)
        hf_resolve(argv[2], argv[3], argv[4], argv[5] if len(argv) == 6 else None)
    else:
        fail(f"unknown helper command: {command}", 2)


if __name__ == "__main__":
    main(sys.argv)
