"""Check the Git index. Never include a matched line or image value in output."""
import re
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args])


def secret_files(pattern, *paths):
    result = subprocess.run(["git", "grep", "--cached", "-IlzE", "-e", pattern, "--", *paths],
                            stdout=subprocess.PIPE)
    if result.returncode not in (0, 1):
        sys.exit("Credential scan failed; refusing to assume a clean index.")
    return set(result.stdout.split(b"\0")) - {b""}


def scan():
    hits = secret_files(
        r"-----BEGIN [A-Z ]*PRIVATE KEY-----|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|"
        r"github_pat_[A-Za-z0-9_]{40,}|xox[baprs]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9]{32,}|"
        r"tskey-[A-Za-z0-9-]{16,}|magnet:\?xt=urn:|<ApiKey>[[:alnum:]]{16,}</ApiKey>|"
        r"[?&](apikey|passkey)=[[:alnum:]]{16,}|^[[:space:]]*(WebUI\\)?Password_(PBKDF2|ha1)=",
        ".")
    hits |= secret_files(
        r"""^[A-Za-z_]*(PASSWORD|SECRET|TOKEN)[A-Za-z_]*=[^$"'[:space:]C][^[:space:]]{7,}""",
        ".", ":!*.md", ":!tests/", ":!scripts/", ":!backup/")
    for path in sorted(hits):
        print("Possible credential or private transfer link:", repr(path.decode(errors="replace")))
    return bool(hits)


# Version tags are supported for existing update policies. A supplied digest
# must be complete, even if the preceding version tag would pass by itself.
PIN = re.compile(r"[a-zA-Z0-9._/-]+(?::[0-9]+/[a-zA-Z0-9._/-]+)?"
                 r"(?::v?[0-9]+(?:[._-][a-zA-Z0-9]+)*(?:@sha256:[a-f0-9]{64})?"
                 r"|@sha256:[a-f0-9]{64})")


def images():
    failed = False
    for raw in git("ls-files", "-z", "*.container", "*.container.d/*.conf", "*Containerfile").split(b"\0"):
        if not raw:
            continue
        path = raw.decode()
        text = git("show", ":" + path).decode()
        if Path(path).name == "Containerfile":
            refs = re.findall(r"^\s*FROM[ \t]+(\S+)", text, re.M | re.I)
            valid_count = bool(refs)
        else:
            refs = re.findall(r"^[ \t]*Image[ \t]*=(.*)$", text, re.M)
            valid_count = len(refs) == 1 if path.endswith(".container") else len(refs) <= 1
        if not valid_count or any(not PIN.fullmatch(ref.strip()) for ref in refs):
            print("Missing, duplicate or unpinned image:", repr(path))
            failed = True
    return failed


if __name__ == "__main__":
    credentials_failed = scan()
    sys.exit(int(images() or credentials_failed))
