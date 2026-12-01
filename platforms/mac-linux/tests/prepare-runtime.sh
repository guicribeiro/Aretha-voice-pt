#!/usr/bin/env bash
# Offline checks with synthetic build tools. Optionally pass a real base model.
set -eu
script="$(cd "$(dirname "$0")/.." && pwd)/scripts/prepare-runtime.sh"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/tools"
export XDG_DATA_HOME="$fixture/data" MOCK_BUILD_LOG="$fixture/build.log"
runtime="$XDG_DATA_HOME/aretha-voice-pt/runtime"
for tool in ffmpeg pactl git; do
  printf '#!/bin/sh\nexit 0\n' > "$fixture/tools/$tool"
done
cat > "$fixture/tools/cmake" <<'STUB'
#!/bin/sh
echo call >> "$MOCK_BUILD_LOG"
if [ "$1" = --build ]; then
  mkdir -p "$2/bin"
  printf '#!/bin/sh\nexit 0\n' > "$2/bin/whisper-cli"
fi
STUB
cat > "$fixture/tools/curl" <<'STUB'
#!/bin/sh
while [ "$1" != --output ]; do shift; done
printf 'invalid download' > "$2"
STUB
printf '#!/bin/sh\necho Linux\n' > "$fixture/tools/uname"
chmod +x "$fixture/tools/"*
export PATH="$fixture/tools:$PATH"
if bash "$script" >"$fixture/out" 2>&1; then exit 1; fi
grep -q SHA-256 "$fixture/out"
test ! -e "$runtime/models/ggml-base.bin"
test "$(find "$runtime" -name '*.part' | wc -l)" -eq 0
test "$(cat "$runtime/.whisper-version")" = v1.9.6
echo 'PASS corrupt download rejected and staged files cleaned'
if [ "$#" -gt 0 ]; then
  cp "$1" "$runtime/models/ggml-base.bin"
  previous="$(wc -l < "$MOCK_BUILD_LOG")"
  bash "$script" >/dev/null
  test "$(wc -l < "$MOCK_BUILD_LOG")" = "$previous"
  echo 'PASS verified real model reused without rebuilding or redownloading'
fi
printf '#!/bin/sh\necho Unsupported\n' > "$fixture/tools/uname"
if bash "$script" >"$fixture/out" 2>&1; then exit 1; fi
grep -q 'macOS ou Linux' "$fixture/out"
echo 'PASS unsupported OS rejected'
