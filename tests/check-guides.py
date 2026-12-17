"""Check module guidance from the repository root without running examples."""
import re
import sys
from pathlib import Path


def check(manifest, routes):
    guide = manifest.with_name("AGENTS.md")
    if not guide.is_file() or guide.is_symlink():
        yield "missing local guide"
        return
    if f"]({guide})" not in routes:
        yield "missing link from root AGENTS.md"
    text = guide.read_text()
    if not text.startswith(f"# {guide.parent.name}: "):
        yield "expected '# <module-id>: <purpose>'"
    sections = re.split(r"^## (.+)$", text, flags=re.M)
    for heading in ("Scope", "Safety", "Verification"):
        bodies = [body for title, body in zip(sections[1::2], sections[2::2])
                  if title == heading]
        if len(bodies) != 1 or not bodies[0].strip():
            yield f"expected one nonempty ## {heading} section"
        elif heading == "Verification":
            commands = re.findall(r"`bash tests/local-ci\.sh ([^`]+)`", bodies[0])
            if not commands:
                yield "include a targeted local CI command"
            for command in commands:
                for area in command.split():
                    if not re.fullmatch(r"[a-z0-9-]+", area) or not Path(f"tests/{area}.test.sh").is_file():
                        yield f"unknown test area: {area}"


routes = Path("AGENTS.md").read_text()
manifests = sorted(Path("modules").glob("*/module.conf"))
if not manifests:
    sys.exit("No module manifests found")
errors = [f"{path.parent}/AGENTS.md: {error}"
          for path in manifests for error in check(path, routes)]
if errors:
    sys.exit("\n".join(errors))
