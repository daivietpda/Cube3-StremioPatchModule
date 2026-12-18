#!/usr/bin/env bash
# build.sh: Host policy tests + Zygisk libs + Magisk zip -> dist/<id>-<version>.zip
# Auto-detects Android NDK (or set NDK=/path/to/ndk). Works on Linux, macOS, WSL, and Git Bash.
set -euo pipefail
cd "$(dirname "$0")"

find_ndk() {
  local explicit=() detected=()
  [ -n "${NDK:-}" ] && explicit+=("$NDK")
  [ -n "${ANDROID_NDK_HOME:-}" ] && explicit+=("$ANDROID_NDK_HOME")
  [ -n "${ANDROID_NDK_ROOT:-}" ] && explicit+=("$ANDROID_NDK_ROOT")
  local d
  for d in /c/Android-SDK/ndk/* /mnt/c/Android-SDK/ndk/* "$HOME"/android-ndk/*; do
    [ -d "$d" ] && detected+=("$d")
  done

  local cand h
  if [ ${#explicit[@]} -gt 0 ]; then
    for cand in "${explicit[@]}"; do
      for h in linux-x86_64 darwin-x86_64 windows-x86_64; do
        if [ -d "$cand/toolchains/llvm/prebuilt/$h/bin" ]; then
          printf '%s:%s\n' "$cand" "$cand/toolchains/llvm/prebuilt/$h/bin"
          return 0
        fi
      done
    done
  fi

  # Prefer the highest versioned directory when globbing SDK folders.
  if [ ${#detected[@]} -gt 0 ]; then
    while IFS= read -r cand; do
      for h in linux-x86_64 darwin-x86_64 windows-x86_64; do
        if [ -d "$cand/toolchains/llvm/prebuilt/$h/bin" ]; then
          printf '%s:%s\n' "$cand" "$cand/toolchains/llvm/prebuilt/$h/bin"
          return 0
        fi
      done
    done < <(printf '%s\n' "${detected[@]}" | awk '!seen[$0]++' | if printf '1\n2\n' | sort -V >/dev/null 2>&1; then sort -Vr; else sort -r; fi)
  fi
  return 1
}

NDK_INFO=$(find_ndk) || { echo "Android NDK not found (set NDK=...)" >&2; exit 1; }
NDK=${NDK_INFO%%:*}
TC=${NDK_INFO#*:}
CXX=$TC/clang++
[ -x "$CXX" ] || CXX=$TC/clang++.exe
[ -x "$CXX" ] || { echo "clang++ not found in $TC" >&2; exit 1; }
echo "Using NDK: $NDK"

ID=$(sed -n 's/^id=//p' module/module.prop | tr -d '\r')
VER=$(sed -n 's/^version=//p' module/module.prop | tr -d '\r')
[ -n "$ID" ] && [ -n "$VER" ] || { echo "Missing id/version in module/module.prop" >&2; exit 1; }
OUT="dist/${ID//_/-}-$VER.zip"

B=build
rm -rf "$B"
mkdir -p "$B/zip/zygisk" dist

# Run host policy tests when a C++17 host compiler is available.
HOST_CXX=""
for hcxx in g++ clang++; do
  if command -v "$hcxx" >/dev/null 2>&1 && \
     printf '#include <string_view>\nint main(){}\n' | "$hcxx" -std=c++17 -x c++ - -fsyntax-only >/dev/null 2>&1; then
    HOST_CXX=$hcxx
    break
  fi
done
if [ -n "$HOST_CXX" ]; then
  echo "Running host policy tests with $HOST_CXX..."
  "$HOST_CXX" -std=c++17 -fno-exceptions -fno-rtti -Wall -Wextra -Werror \
    tests/codec_policy_test.cpp -o "$B/codec_policy_test"
  "$B/codec_policy_test"
  rm -f "$B/codec_policy_test"
else
  echo "Skipping host policy tests (no C++17 host compiler in PATH)"
fi

for abi in armeabi-v7a:armv7a-linux-androideabi26 arm64-v8a:aarch64-linux-android26; do
  a=${abi%%:*}
  t=${abi#*:}
  "$CXX" --target="$t" -std=c++17 -O2 -fPIC -shared -fvisibility=hidden -fno-exceptions -fno-rtti \
    -ffile-prefix-map="$PWD"=. -static-libstdc++ -Wall -Wextra -Werror -Wl,--gc-sections \
    -Wl,--exclude-libs,ALL -Wl,-s jni/stremio_fel.cpp -o "$B/zip/zygisk/$a.so" -llog -ldl
done

cp module/module.prop lib/libdvfelplay.so "$B/zip/"
if grep -aqE "/home/|/Users/|$(id -un)" "$B"/zip/zygisk/*.so; then
  echo "personal path in binary" >&2
  exit 1
fi

rm -f "$OUT"
if command -v zip >/dev/null 2>&1; then
  (cd "$B/zip" && zip -qr9 "../../$OUT" .)
else
  PY=""
  for c in python3 python; do
    if "$c" -c "" >/dev/null 2>&1; then
      PY=$c
      break
    fi
  done
  [ -n "$PY" ] || { echo "need zip or python" >&2; exit 1; }
  "$PY" - "$B/zip" "$OUT" <<'PYEOF'
import sys, os, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for root, _, files in os.walk(src):
        for f in sorted(files):
            full = os.path.join(root, f)
            z.write(full, os.path.relpath(full, src).replace(os.sep, "/"))
PYEOF
fi
ls -la "$OUT"
