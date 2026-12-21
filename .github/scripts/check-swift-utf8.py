from pathlib import Path
import sys

root = Path(__file__).resolve().parents[2] / "native-ios"
errors = []
for path in sorted(root.rglob("*.swift")):
    try:
        path.read_bytes().decode("utf-8", errors="strict")
    except UnicodeDecodeError as error:
        errors.append(f"{path.relative_to(root)}: invalid UTF-8 at byte {error.start}: {error.reason}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("All native-ios Swift sources are valid UTF-8.")
