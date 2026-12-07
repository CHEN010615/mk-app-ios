#!/usr/bin/env python3
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
pages = root / "AppModules/Sources/MKPages"
boundary_names = re.compile(
    r"\b(?:openCore|PickerFileSource|PickerFolderSource|BookmarkSourceResolver|"
    r"KeychainSecretStore|ForegroundOnlyScheduler)\b"
)
violations = [
    f"{path.relative_to(root)}:{number}: {match.group()}"
    for path in sorted(pages.rglob("*.swift"))
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1)
    if (match := boundary_names.search(line))
]
if violations:
    for violation in violations:
        print(violation, file=sys.stderr)
    sys.exit(1)
