#!/usr/bin/env bash
set -Eeuo pipefail

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pro-dev-verify.XXXXXXXX")"
trap 'rm -rf -- "$WORK_DIR"' EXIT

MISSING=0
FAILED=0
CHECKED=0

pass() {
  CHECKED=$((CHECKED + 1))
  printf 'PASS  %s\n' "$*"
}

fail() {
  FAILED=$((FAILED + 1))
  printf 'FAIL  %s\n' "$*" >&2
}

version() {
  local label="$1"
  shift
  local output status
  set +e
  output="$("$@" 2>&1)"
  status=$?
  set -e
  if (( status == 0 )); then
    pass "$label: $(printf '%s\n' "$output" | sed -n '1p')"
  else
    fail "$label: $(printf '%s\n' "$output" | sed -n '1p')"
  fi
}

required_commands=(
  bash git curl jq rg fdfind fzf tmux nvim shellcheck direnv
  cc make cmake ninja gdb strace
  python3 pipx uv pre-commit node npm gh sqlite3
)

printf '%s\n' '== Required commands =='
for command_name in "${required_commands[@]}"; do
  if command -v "$command_name" >/dev/null 2>&1; then
    pass "$command_name -> $(command -v "$command_name")"
  else
    MISSING=$((MISSING + 1))
    printf 'MISS  %s\n' "$command_name" >&2
  fi
done

printf '\n%s\n' '== Versions and configuration =='
version Git git --version
version GitHub-CLI gh --version
version Python python3 --version
version uv uv --version
version pre-commit pre-commit --version
version Node.js node --version
version npm npm --version
version CMake cmake --version
version ShellCheck shellcheck --version
version SQLite sqlite3 --version

if git lfs version >/dev/null 2>&1; then
  pass "$(git lfs version)"
else
  fail 'Git LFS is not operational'
fi
if [[ "$(git config --global --includes init.defaultBranch || true)" == "main" ]]; then
  pass 'Git default branch is main'
else
  fail 'Git default branch configuration is missing'
fi

printf '\n%s\n' '== Native smoke tests =='
if command -v cc >/dev/null 2>&1; then
  cat > "$WORK_DIR/smoke.c" <<'EOF'
#include <stdio.h>
int main(void) { puts("c-ok"); return 0; }
EOF
  if cc "$WORK_DIR/smoke.c" -o "$WORK_DIR/smoke-c" && [[ "$("$WORK_DIR/smoke-c")" == "c-ok" ]]; then
    pass 'C compiler built and ran an executable'
  else
    fail 'C compiler smoke test'
  fi
fi

if command -v python3 >/dev/null 2>&1; then
  if [[ "$(python3 -c 'import sqlite3, venv; print("python-ok")')" == "python-ok" ]]; then
    pass 'Python imported sqlite3 and venv'
  else
    fail 'Python standard-library smoke test'
  fi
fi

if command -v node >/dev/null 2>&1; then
  if [[ "$(node -e 'console.log("node-ok")')" == "node-ok" ]]; then
    pass 'Node.js executed JavaScript'
  else
    fail 'Node.js smoke test'
  fi
fi

if command -v sqlite3 >/dev/null 2>&1; then
  if [[ "$(sqlite3 :memory: 'SELECT 41 + 1;')" == "42" ]]; then
    pass 'SQLite executed an in-memory query'
  else
    fail 'SQLite smoke test'
  fi
fi

printf '\n%s\n' '== Optional runtime smoke tests =='
if command -v go >/dev/null 2>&1; then
  version Go go version
  cat > "$WORK_DIR/smoke.go" <<'EOF'
package main
import "fmt"
func main() { fmt.Println("go-ok") }
EOF
  if [[ "$(go run "$WORK_DIR/smoke.go")" == "go-ok" ]]; then
    pass 'Go compiled and ran a program'
  else
    fail 'Go smoke test'
  fi
else
  printf 'SKIP  Go (not installed)\n'
fi

if command -v rustc >/dev/null 2>&1; then
  version Rust rustc --version
  cat > "$WORK_DIR/smoke.rs" <<'EOF'
fn main() { println!("rust-ok"); }
EOF
  if rustc "$WORK_DIR/smoke.rs" -o "$WORK_DIR/smoke-rust" && [[ "$("$WORK_DIR/smoke-rust")" == "rust-ok" ]]; then
    pass 'Rust compiled and ran a program'
  else
    fail 'Rust smoke test'
  fi
else
  printf 'SKIP  Rust (not installed)\n'
fi

if command -v javac >/dev/null 2>&1; then
  version Java javac -version
  cat > "$WORK_DIR/Smoke.java" <<'EOF'
class Smoke { public static void main(String[] args) { System.out.println("java-ok"); } }
EOF
  if javac "$WORK_DIR/Smoke.java" && [[ "$(java -cp "$WORK_DIR" Smoke)" == "java-ok" ]]; then
    pass 'Java compiled and ran a program'
  else
    fail 'Java smoke test'
  fi
else
  printf 'SKIP  Java (not installed)\n'
fi

if command -v dotnet >/dev/null 2>&1; then
  version .NET dotnet --version
else
  printf 'SKIP  .NET (not installed)\n'
fi

if command -v docker >/dev/null 2>&1; then
  version Docker-CLI docker --version
  if docker info >/dev/null 2>&1; then
    pass 'Docker daemon is accessible'
  else
    fail 'Docker CLI exists but its daemon is not accessible to this user'
  fi
else
  printf 'SKIP  Docker (not installed)\n'
fi

printf '\n== Summary: %d passed, %d missing commands, %d failed checks ==\n' \
  "$CHECKED" "$MISSING" "$FAILED"
df -h /
(( MISSING == 0 && FAILED == 0 ))
