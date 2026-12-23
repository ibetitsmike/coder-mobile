#!/usr/bin/env python3
"""Fails when a Kotlin file imports a name it never uses. The Kotlin compiler does not report these."""
import re
import sys
from pathlib import Path

# Kotlin calls these through syntax, so a file can need the import without the name.
DELEGATES = {"getValue", "setValue", "provideDelegate"}
OPERATORS = {
    "plus", "minus", "times", "div", "rem", "rangeTo", "rangeUntil", "unaryMinus", "unaryPlus", "not", "inc", "dec",
    "plusAssign", "minusAssign", "timesAssign", "divAssign", "remAssign",
    "get", "set", "contains", "invoke", "iterator", "next", "hasNext", "compareTo", "equals",
}

source = Path(__file__).resolve().parent.parent / "app/src"
files = sorted(source.rglob("*.kt"))
if not files:
    sys.exit(f"No Kotlin files in {source}")
unused = 0
for path in files:
    lines = path.read_text(encoding="utf-8").splitlines()
    body = "\n".join(line for line in lines if not line.startswith(("import ", "package ")))
    words = set(re.findall(r"\w+", body))
    for number, line in enumerate(lines, 1):
        match = re.match(r"import ([\w.`]+)(?: as (\w+))?", line)
        if not match or line.rstrip().endswith("*"):
            continue
        name = match[2] or match[1].rsplit(".", 1)[-1].strip("`")
        if name in words or name in OPERATORS or re.fullmatch(r"component\d+", name) or name in DELEGATES and "by" in words:
            continue
        print(f"{path.relative_to(source.parent.parent)}:{number}: unused {line}")
        unused += 1
sys.exit(1 if unused else 0)
