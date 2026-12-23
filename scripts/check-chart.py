"""Check that the Helm chart, with its defaults, gives the same objects as k8s/.

Usage: helm template taskflow charts/taskflow -n taskflow --skip-tests \\
         | python scripts/check-chart.py
Only the image version may differ: a release sets it in k8s/. Needs PyYAML.
"""

import difflib
import re
import sys
from pathlib import Path

import yaml


def objects(text):
    found = {}
    for item in yaml.safe_load_all(text):
        if item and item["kind"] != "Namespace":  # Helm never owns the namespace
            found[f"{item['kind']}/{item['metadata']['name']}"] = item
    # Quantities such as 100m compare as text; the TaskFlow version is ignored
    return re.sub(r"(m1n1m0n0/taskflow):\S+", r"\1:VERSION", yaml.safe_dump(found))


manifests = "\n---\n".join(
    path.read_text(encoding="utf-8") for path in sorted(Path("k8s").glob("*.yaml"))
)
expected, actual = objects(manifests), objects(sys.stdin.read())
if expected != actual:
    lines = difflib.unified_diff(
        expected.splitlines(), actual.splitlines(), "k8s/", "chart", lineterm=""
    )
    sys.exit("The chart and k8s/ differ:\n" + "\n".join(lines))
print(f"The chart gives the same {len(yaml.safe_load(actual))} objects as k8s/")
