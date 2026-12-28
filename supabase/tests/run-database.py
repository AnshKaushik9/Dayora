"""Runs the pgTAP files against the new, empty database of `local_stack.py start check`."""
from pathlib import Path
import re
import subprocess

from local_stack import container

FOLDER = Path(__file__).parent / "database"


def run(file):
    result = subprocess.run(
        ["docker", "exec", "-i", container("check"), "psql", "-XqAt", "-U", "postgres", "-v", "ON_ERROR_STOP=1"],
        input=file.read_text(encoding="utf-8"), capture_output=True, text=True, encoding="utf-8", timeout=100)
    passed = len(re.findall(r"^ok \d+", result.stdout, re.M))
    planned = sum(map(int, re.findall(r"^1\.\.(\d+)$", result.stdout, re.M)))
    problems = re.findall(r"^not ok.*|^# .*", result.stdout, re.M)
    good = result.returncode == 0 and passed == planned > 0 and not problems
    print(f"{'ok    ' if good else 'FAILED'} {file.name}: {passed} of {planned}")
    if not good:
        print("\n".join(problems[:10]) or result.stderr[:600])
    return passed, good


results = [run(file) for file in sorted(FOLDER.glob("*.test.sql"))]
print("total", sum(passed for passed, _ in results))
raise SystemExit(0 if all(good for _, good in results) else 1)
