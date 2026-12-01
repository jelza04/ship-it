#!/usr/bin/env bash
# secret-scan.sh [PATH...]: a tiny "did somebody commit a secret?" check. Fails (exit 1) when it finds one.
# Real teams use gitleaks / trufflehog / GitHub secret scanning. This one shows the idea in 20 lines.
paths=("$@"); [ ${#paths[@]} -gt 0 ] || paths=(app)
patterns=(
  'AKIA[0-9A-Z]{16}'                                            # an AWS access key id
  '-----BEGIN ([A-Z]+ )?PRIVATE KEY-----'                       # a private key
  '(password|passwd|secret|token|api[_-]?key)[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"'[:space:]$]{8,}["'"'"']'   # password = "something"
)
found=0
# Only flags that BOTH GNU grep and BusyBox grep (the build Pod's tools image) understand: a flag the scanner does not know
# makes grep exit 2 with a usage message, and an old version of this script hid that and printed "no secrets found".
for p in "${patterns[@]}"; do
  out=$(grep -rHEni -e "$p" "${paths[@]}" 2>&1); rc=$?
  if [ $rc -eq 0 ]; then out=$(printf '%s\n' "$out" | grep -v -e '/__pycache__/' -e '^Binary file' -e '/\.git/'); [ -n "$out" ] && { printf '%s\n' "$out"; found=1; }
  elif [ $rc -ne 1 ]; then echo "✖ the secret scanner itself failed (grep exit $rc): $out" >&2; exit 2; fi
done
if [ $found -eq 1 ]; then echo "✖ possible secret(s) found above. Remove them, rotate them, and use a Kubernetes Secret / the credential store."; exit 1; fi
echo "✔ no secrets found in: ${paths[*]}"
