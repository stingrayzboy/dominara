#!/usr/bin/env python3
"""Manage hashed, per-client credentials for the local AI gateway."""

import argparse
import hashlib
import json
import os
import re
import secrets
import stat
import sys
import tempfile
from pathlib import Path


DEFAULT_FILE = Path.home() / "homeserver/appdata/ai-gateway/clients/client-tokens.json"
CLIENT_ID = re.compile(r"^[a-z0-9][a-z0-9_-]{1,31}$")


def normalize_registry_path(path):
    path = path.expanduser().absolute()
    managed_root = Path.home() / "homeserver"
    try:
        relative = path.relative_to(managed_root)
    except ValueError:
        if path.is_symlink():
            raise ValueError("refusing a symbolic link in the client-token path")
        return path.parent.resolve() / path.name
    current = managed_root
    if current.is_symlink():
        raise ValueError("refusing a symbolic link in the client-token path")
    for part in relative.parts[:-1]:
        current = current / part
        if current.is_symlink():
            raise ValueError("refusing a symbolic link in the client-token path")
    if path.is_symlink():
        raise ValueError("refusing a symbolic link in the client-token path")
    return path


def read_registry(path):
    path = normalize_registry_path(path)
    try:
        info = path.lstat()
    except FileNotFoundError:
        return {}
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
        raise ValueError("refusing a non-regular client-token registry")
    if info.st_mode & 0o077:
        raise ValueError("client-token registry permissions must be 600 or stricter")
    with path.open("r", encoding="utf-8") as source:
        data = json.load(source)
    if not isinstance(data, dict) or any(not isinstance(value, dict) for value in data.values()):
        raise ValueError("client-token registry has an invalid format")
    return data


def write_registry(path, registry):
    path = normalize_registry_path(path)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.parent.is_symlink() or path.is_symlink():
        raise ValueError("refusing a symbolic link in the client-token path")
    fd, temp_name = tempfile.mkstemp(prefix=".client-tokens.", dir=path.parent)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as target:
            json.dump(registry, target, indent=2, sort_keys=True)
            target.write("\n")
            target.flush()
            os.fsync(target.fileno())
        os.replace(temp_name, path)
        os.chmod(path, 0o600)
    finally:
        try:
            os.unlink(temp_name)
        except FileNotFoundError:
            pass


def export_path(registry_path, client_id):
    return registry_path.parent.parent / "credential-exports" / f"{client_id}.token"


def write_export(path, token):
    path = normalize_registry_path(path)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.parent.is_symlink() or path.is_symlink():
        raise ValueError("refusing a symbolic link in the credential export path")
    os.chmod(path.parent, 0o700)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as target:
        target.write(token)
        target.flush()
        os.fsync(target.fileno())


def remove_export(path):
    path = normalize_registry_path(path)
    try:
        info = path.lstat()
    except FileNotFoundError:
        return
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
        raise ValueError("refusing a non-regular credential export file")
    path.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", type=Path, default=DEFAULT_FILE, help=argparse.SUPPRESS)
    commands = parser.add_subparsers(dest="action", required=True)
    add = commands.add_parser("add", help="create a credential export file for one client")
    add.add_argument("client_id")
    add.add_argument("--kind", choices=("opencode", "ai-client"), required=True)
    revoke = commands.add_parser("revoke", help="revoke a client credential immediately")
    revoke.add_argument("client_id")
    forget = commands.add_parser("forget-export", help="remove a transferred credential export file")
    forget.add_argument("client_id")
    commands.add_parser("list", help="list client IDs without exposing credentials")
    args = parser.parse_args()
    args.registry = normalize_registry_path(args.registry)
    try:
        registry = read_registry(args.registry)
        if args.action == "list":
            for client_id, record in sorted(registry.items()):
                print(f"{client_id}\t{record.get('kind', 'unknown')}")
            return 0
        client_id = args.client_id
        if not CLIENT_ID.fullmatch(client_id):
            raise ValueError("client ID must be 2–32 lowercase letters, digits, '_' or '-'")
        if args.action == "revoke":
            if client_id not in registry:
                raise ValueError("client ID is not registered")
            del registry[client_id]
            write_registry(args.registry, registry)
            remove_export(export_path(args.registry, client_id))
            print(f"Revoked {client_id}.")
            return 0
        if args.action == "forget-export":
            if client_id not in registry:
                raise ValueError("client ID is not registered")
            remove_export(export_path(args.registry, client_id))
            print(f"Removed the credential export file for {client_id}.")
            return 0
        if client_id in registry:
            raise ValueError("client ID already exists; revoke it before creating a replacement")
        token = "dai_" + secrets.token_urlsafe(36)
        registry[client_id] = {
            "kind": args.kind,
            "token_sha256": hashlib.sha256(token.encode()).hexdigest(),
        }
        credential_file = export_path(args.registry, client_id)
        write_export(credential_file, token)
        try:
            write_registry(args.registry, registry)
        except (OSError, ValueError):
            remove_export(credential_file)
            raise
        print(f"Created {client_id}; transfer this mode-600 credential file securely: {credential_file}")
        return 0
    except (OSError, ValueError, json.JSONDecodeError) as error:
        print(f"ai-client-token: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
