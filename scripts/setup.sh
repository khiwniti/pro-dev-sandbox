#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
UV_VERSION="${UV_VERSION:-0.13.16}"
NVM_VERSION="${NVM_VERSION:-v0.42.0}"
GO_VERSION="${GO_VERSION:-1.27.5}"
RUST_TOOLCHAIN="${RUST_TOOLCHAIN:-stable}"
GH_KEY_SHA256="6084d5d7bd8e288441e0e94fc6275570895da18e6751f70f057485dc2d1a811b"

export PATH="$HOME/.local/bin:/usr/local/go/bin:$HOME/.cargo/bin:$PATH"

PLAN=0
APT_UPDATED=0
WORK_DIR=""
PROFILES=()

usage() {
  cat <<'EOF'
Usage: ./scripts/setup.sh [--plan] [PROFILE ...]

Default profile: core

Profiles:
  core           Build/terminal tools, Git/GitHub, Python+uv, pre-commit, Node.js
  node           Ensure Node.js LTS using an existing nvm or a pinned nvm install
  go             Install Go using the official archive and published SHA-256
  rust           Install rustup, stable Rust, rustfmt, and Clippy
  jvm            Install OpenJDK 21 and Maven from Ubuntu
  dotnet         Install the .NET 10 SDK from Ubuntu
  docker         Install Docker Engine and Compose on a systemd-enabled host
  all-languages  Install go, rust, jvm, and dotnet
  verify         Run native smoke tests and report installed versions

Options:
  --plan         Print selected operations without changing the system
  -h, --help     Show this help

Version overrides:
  UV_VERSION=0.13.16 NVM_VERSION=v0.42.0 GO_VERSION=1.27.5 RUST_TOOLCHAIN=stable

Run as the intended development user, not through sudo. The script uses sudo
only for system package and service operations. Existing runtimes are preserved;
an existing different Go or Rust installation is not replaced automatically.
EOF
}

log() {
  printf '\n==> %s\n' "$*"
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
    rm -rf -- "$WORK_DIR"
  fi
}
trap cleanup EXIT

ensure_work_dir() {
  if [[ -z "$WORK_DIR" ]]; then
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pro-dev-sandbox.XXXXXXXX")"
  fi
}

as_root() {
  if (( EUID == 0 )); then
    "$@"
  else
    command -v sudo >/dev/null 2>&1 || die "sudo is required for system operations"
    sudo "$@"
  fi
}

apt_update() {
  if (( APT_UPDATED == 0 )); then
    as_root apt-get -o Acquire::ForceIPv4=true update
    APT_UPDATED=1
  fi
}

apt_install() {
  apt_update
  as_root env DEBIAN_FRONTEND=noninteractive \
    apt-get -o Acquire::ForceIPv4=true \
    -o Dpkg::Options::=--force-confdef \
    -o Dpkg::Options::=--force-confold \
    install -y --no-install-recommends "$@"
}

require_supported_host() {
  [[ -r /etc/os-release ]] || die "Cannot identify this operating system"
  local ID VERSION_ID
  # shellcheck source=/dev/null
  . /etc/os-release
  local arch
  [[ "$ID" == "ubuntu" && "$VERSION_ID" == "24.04" ]] ||
    die "Supported target: Ubuntu 24.04; detected $ID $VERSION_ID"
  arch="$(dpkg --print-architecture)"
  [[ "$arch" == "arm64" || "$arch" == "amd64" ]] ||
    die "Supported architectures: arm64 and amd64; detected $arch"
}

require_disk() {
  local minimum_kib="$1"
  local available_kib
  available_kib="$(df -Pk / | awk 'NR == 2 {print $4}')"
  (( available_kib >= minimum_kib )) ||
    die "Insufficient free disk space on /; requested safety margin: $((minimum_kib / 1024)) MiB"
}

install_gh_repository() {
  log "Adding GitHub CLI's signed APT repository"
  ensure_work_dir
  local key="$WORK_DIR/githubcli-archive-keyring.gpg"
  local source="$WORK_DIR/github-cli.list"
  local arch
  arch="$(dpkg --print-architecture)"

  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "$key"
  printf '%s  %s\n' "$GH_KEY_SHA256" "$key" | sha256sum -c -
  as_root install -d -m 0755 /etc/apt/keyrings
  as_root install -m 0644 "$key" /etc/apt/keyrings/githubcli-archive-keyring.gpg
  printf 'deb [arch=%s signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' \
    "$arch" > "$source"
  as_root install -m 0644 "$source" /etc/apt/sources.list.d/github-cli.list
  APT_UPDATED=0
}

configure_user() {
  log "Installing idempotent Git and shell defaults"
  local config_dir="$HOME/.config/dev-sandbox"
  local git_include="$HOME/.config/git/sandbox.inc"
  local bashrc="$HOME/.bashrc"
  local marker='# >>> professional-dev-sandbox >>>'
  local includes

  install -d -m 0755 "$config_dir" "$HOME/.config/git" "$HOME/.local/bin" "$HOME/src"
  install -m 0644 "$PROJECT_ROOT/config/shell.sh" "$config_dir/shell.sh"
  install -m 0644 "$PROJECT_ROOT/config/gitconfig" "$git_include"

  touch "$bashrc"
  if ! grep -Fqx -- "$marker" "$bashrc"; then
    printf "\n%s\n[ -r \"\$HOME/.config/dev-sandbox/shell.sh\" ] && . \"\$HOME/.config/dev-sandbox/shell.sh\"\n%s\n" \
      "$marker" '# <<< professional-dev-sandbox <<<' >> "$bashrc"
  fi

  includes="$(git config --global --get-all include.path 2>/dev/null || true)"
  if ! grep -Fqx -- "$git_include" <<< "$includes"; then
    git config --global --add include.path "$git_include"
  fi
  git lfs install

  if command -v fdfind >/dev/null 2>&1 && [[ ! -e "$HOME/.local/bin/fd" && ! -L "$HOME/.local/bin/fd" ]]; then
    ln -s "$(command -v fdfind)" "$HOME/.local/bin/fd"
  fi
  if command -v batcat >/dev/null 2>&1 && ! command -v bat >/dev/null 2>&1 && [[ ! -e "$HOME/.local/bin/bat" && ! -L "$HOME/.local/bin/bat" ]]; then
    ln -s "$(command -v batcat)" "$HOME/.local/bin/bat"
  fi
}

install_python_tools() {
  log "Installing isolated Python tooling"
  if ! command -v uv >/dev/null 2>&1; then
    pipx install "uv==$UV_VERSION"
    hash -r
  else
    printf 'Preserving existing uv: %s\n' "$(uv --version)"
  fi
  command -v uv >/dev/null 2>&1 || die "uv was installed but is not on PATH"

  if ! command -v pre-commit >/dev/null 2>&1; then
    uv tool install pre-commit
    hash -r
  else
    printf 'Preserving existing %s\n' "$(pre-commit --version)"
  fi
}

install_node() {
  if (( PLAN )); then
    printf 'Would preserve Node.js/npm when present, or install LTS through nvm %s.\n' "$NVM_VERSION"
    return
  fi

  log "Checking Node.js and npm"
  if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
    printf 'Preserving existing Node.js %s and npm %s\n' "$(node --version)" "$(npm --version)"
    return
  fi

  command -v git >/dev/null 2>&1 || die "git is required before the standalone node profile"
  local nvm_dir="${NVM_DIR:-$HOME/.nvm}"
  if [[ ! -s "$nvm_dir/nvm.sh" ]]; then
    [[ ! -e "$nvm_dir" ]] || die "$nvm_dir exists but does not contain nvm.sh"
    git clone --depth 1 --branch "$NVM_VERSION" https://github.com/nvm-sh/nvm.git "$nvm_dir"
  fi

  export NVM_DIR="$nvm_dir"
  set +u
  # shellcheck source=/dev/null
  . "$nvm_dir/nvm.sh"
  set -u
  nvm install --lts
  nvm alias default 'lts/*'
  hash -r
}

install_core() {
  if (( PLAN )); then
    cat <<EOF
Would install signed Ubuntu build, debugging, terminal, Python, SQLite, and Git tools.
Would add GitHub CLI's official repository after verifying its published key SHA-256.
Would install uv==$UV_VERSION through pipx and pre-commit through uv when absent.
Would install managed Git defaults and a small Bash/direnv/nvm initialization block.
Would preserve existing Node.js/npm or install Node.js LTS through nvm $NVM_VERSION.
Would not change the default shell, Git identity, credentials, or project dependencies.
EOF
    return
  fi

  require_disk 2097152
  log "Installing APT prerequisites"
  apt_install ca-certificates curl gnupg

  local gh_package=()
  if ! command -v gh >/dev/null 2>&1; then
    install_gh_repository
    gh_package=(gh)
  else
    printf 'Preserving existing GitHub CLI: %s\n' "$(gh --version | sed -n '1p')"
  fi

  log "Installing the professional core toolchain"
  apt_install \
    build-essential pkg-config cmake ninja-build gdb strace \
    git git-lfs openssh-client wget rsync \
    python3 python3-dev python3-venv pipx \
    vim neovim tmux zsh \
    jq ripgrep fd-find bat fzf direnv shellcheck tree \
    sqlite3 libsqlite3-dev libssl-dev zlib1g-dev libffi-dev \
    unzip zip tar file less \
    "${gh_package[@]}"

  configure_user
  install_python_tools
  install_node
}

install_go() {
  if (( PLAN )); then
    printf 'Would install Go %s from go.dev after verifying the release metadata SHA-256.\n' "$GO_VERSION"
    printf 'Would preserve, rather than replace, an existing different Go installation.\n'
    return
  fi

  [[ "$GO_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] ||
    die "GO_VERSION must be a stable numeric release such as 1.27.5"
  require_disk 1048576
  log "Installing Go $GO_VERSION"
  if command -v go >/dev/null 2>&1; then
    if go version | grep -Fq "go$GO_VERSION "; then
      printf 'Go %s is already installed.\n' "$GO_VERSION"
      return
    fi
    die "Existing Go at $(command -v go) is preserved; remove or upgrade it using go.dev/doc/install before rerunning"
  fi
  [[ ! -e /usr/local/go ]] || die "/usr/local/go exists but its go binary is not on PATH; refusing to overwrite it"

  ensure_work_dir
  local arch filename metadata archive expected
  arch="$(dpkg --print-architecture)"
  filename="go$GO_VERSION.linux-$arch.tar.gz"
  metadata="$WORK_DIR/go-releases.json"
  archive="$WORK_DIR/$filename"

  curl -fsSL 'https://go.dev/dl/?mode=json&include=all' -o "$metadata"
  expected="$(jq -er --arg version "go$GO_VERSION" --arg filename "$filename" \
    '[.[] | select(.version == $version) | .files[] | select(.filename == $filename and .kind == "archive")] | if length == 1 then .[0].sha256 else empty end' \
    "$metadata")" || die "No official linux/$arch archive found for Go $GO_VERSION"
  curl -fsSL "https://go.dev/dl/$filename" -o "$archive"
  printf '%s  %s\n' "$expected" "$archive" | sha256sum -c -
  as_root tar -C /usr/local -xzf "$archive"
  hash -r
  /usr/local/go/bin/go version
}

install_rust() {
  if (( PLAN )); then
    printf 'Would install rustup with toolchain %s, rustfmt, and Clippy using a SHA-256-verified rustup-init.\n' "$RUST_TOOLCHAIN"
    return
  fi

  require_disk 1572864
  log "Installing Rust toolchain $RUST_TOOLCHAIN"
  if ! command -v rustup >/dev/null 2>&1; then
    if command -v rustc >/dev/null 2>&1; then
      die "An existing non-rustup Rust installation is preserved; remove it before using this profile"
    fi
    ensure_work_dir
    local rust_arch
    case "$(dpkg --print-architecture)" in
      arm64) rust_arch=aarch64-unknown-linux-gnu ;;
      amd64) rust_arch=x86_64-unknown-linux-gnu ;;
    esac
    curl -fsSL "https://static.rust-lang.org/rustup/dist/$rust_arch/rustup-init" \
      -o "$WORK_DIR/rustup-init"
    curl -fsSL "https://static.rust-lang.org/rustup/dist/$rust_arch/rustup-init.sha256" \
      -o "$WORK_DIR/rustup-init.sha256"
    (cd "$WORK_DIR" && sha256sum -c rustup-init.sha256)
    chmod 0755 "$WORK_DIR/rustup-init"
    "$WORK_DIR/rustup-init" -y --no-modify-path --profile minimal \
      --default-toolchain "$RUST_TOOLCHAIN"
    hash -r
  else
    rustup toolchain install "$RUST_TOOLCHAIN" --profile minimal
  fi

  rustup default "$RUST_TOOLCHAIN"
  rustup component add rustfmt clippy --toolchain "$RUST_TOOLCHAIN"
  rustc --version
  cargo --version
}

install_jvm() {
  if (( PLAN )); then
    printf 'Would install OpenJDK 21 and Maven from Ubuntu; project Gradle/Maven wrappers remain preferred.\n'
    return
  fi
  require_disk 1048576
  log "Installing OpenJDK 21 and Maven"
  apt_install openjdk-21-jdk maven
  java -version
  javac -version
}

install_dotnet() {
  if (( PLAN )); then
    printf 'Would install the .NET 10 SDK from Ubuntu 24.04 (ARM64-compatible feed).\n'
    return
  fi
  require_disk 1572864
  log "Installing .NET 10 SDK"
  apt_install dotnet-sdk-10.0
  dotnet --version
}

install_docker() {
  if (( PLAN )); then
    cat <<'EOF'
Would require a running systemd and no conflicting container packages.
Would add Docker's signed APT repository and install Engine, Buildx, and Compose.
Would configure bounded JSON logs on a fresh install and enable the Docker service.
Would not add anyone to the root-equivalent docker group or remove existing packages.
EOF
    return
  fi

  log "Checking Docker host prerequisites"
  local state
  state="$(systemctl is-system-running 2>/dev/null || true)"
  [[ "$state" == "running" || "$state" == "degraded" ]] ||
    die "Docker Engine requires a systemd-enabled host here; detected '$state'. Use the host/VM Docker service instead"

  local package
  local conflicts=()
  for package in docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc; do
    if dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -Fq 'install ok installed'; then
      conflicts+=("$package")
    fi
  done
  (( ${#conflicts[@]} == 0 )) ||
    die "Conflicting packages found: ${conflicts[*]}; follow docs.docker.com/engine/install/ubuntu before continuing"

  require_disk 2097152
  apt_install ca-certificates curl
  ensure_work_dir
  local arch codename UBUNTU_CODENAME VERSION_CODENAME
  arch="$(dpkg --print-architecture)"
  # shellcheck source=/dev/null
  . /etc/os-release
  codename="${UBUNTU_CODENAME:-$VERSION_CODENAME}"

  log "Adding Docker's signed APT repository"
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$WORK_DIR/docker.asc"
  as_root install -d -m 0755 /etc/apt/keyrings
  as_root install -m 0644 "$WORK_DIR/docker.asc" /etc/apt/keyrings/docker.asc
  cat > "$WORK_DIR/docker.sources" <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $codename
Components: stable
Architectures: $arch
Signed-By: /etc/apt/keyrings/docker.asc
EOF
  as_root install -m 0644 "$WORK_DIR/docker.sources" /etc/apt/sources.list.d/docker.sources
  APT_UPDATED=0
  apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

  if [[ ! -e /etc/docker/daemon.json ]]; then
    cat > "$WORK_DIR/daemon.json" <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "50m",
    "max-file": "3"
  }
}
EOF
    as_root install -d -m 0755 /etc/docker
    as_root install -m 0644 "$WORK_DIR/daemon.json" /etc/docker/daemon.json
  else
    printf 'Preserving existing /etc/docker/daemon.json\n'
  fi
  as_root systemctl enable --now docker
  as_root docker version
}

while (( $# > 0 )); do
  case "$1" in
    --plan)
      PLAN=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    core|node|go|rust|jvm|dotnet|docker|all-languages|verify)
      PROFILES+=("$1")
      ;;
    *)
      usage >&2
      die "Unknown argument: $1"
      ;;
  esac
  shift
done

if (( ${#PROFILES[@]} == 0 )); then
  PROFILES=(core)
fi

require_supported_host
for profile in "${PROFILES[@]}"; do
  case "$profile" in
    core) install_core ;;
    node) install_node ;;
    go) install_go ;;
    rust) install_rust ;;
    jvm) install_jvm ;;
    dotnet) install_dotnet ;;
    docker) install_docker ;;
    all-languages)
      install_go
      install_rust
      install_jvm
      install_dotnet
      ;;
    verify)
      if (( PLAN )); then
        printf 'Would run %s/verify.sh.\n' "$SCRIPT_DIR"
      else
        "$SCRIPT_DIR/verify.sh"
      fi
      ;;
  esac
done

if (( PLAN == 0 )); then
  log "Setup complete; open a new shell or run: source ~/.bashrc"
fi
