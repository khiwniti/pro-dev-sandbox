# Professional software-development sandbox

A modular, auditable setup for **Ubuntu 24.04 on ARM64 or x86-64**. It favors signed distribution packages, per-user runtime managers, project-local dependencies, and explicit verification. It does not run `curl | sh`, replace existing runtimes, install global project packages, or change Git identity and credentials.

## Host assessment and design constraints

The target sandbox has 8 CPU threads, 7 GiB RAM, roughly 11 GiB free disk, and no running `systemd`. Therefore:

- Install the core profile first; it has a small footprint and preserves the existing Node.js `nvm` installation.
- Add language runtimes only when work requires them. Keep at least 2 GiB free for builds and caches.
- Do not install a Docker daemon inside this sandbox. Use a Docker service on the host/VM, or run the optional profile on a full systemd-enabled Ubuntu installation.
- Do not install GUI IDEs in a headless sandbox. Use Neovim/Vim locally, or connect a workstation IDE through its supported remote-development mechanism.
- Keep source code in `~/src`, not in this setup directory or temporary storage.

## What each profile provides

| Profile | Tools | Installation source |
|---|---|---|
| `core` | GCC/G++, Make, CMake, Ninja, pkg-config, GDB, strace, OpenSSL/zlib/FFI development headers | Ubuntu signed APT packages |
| `core` | Git, Git LFS, GitHub CLI, OpenSSH, GnuPG | Ubuntu plus GitHub CLI's signed official repository |
| `core` | Neovim, Vim, tmux, zsh, ripgrep, fd, bat, fzf, jq, tree, direnv | Ubuntu signed APT packages |
| `core` | Python 3, venv, pipx, isolated uv, pre-commit | Ubuntu, PyPI through pipx, uv tool environment |
| `core` | Existing Node.js/npm; on a clean user account, Node.js LTS through pinned nvm | Existing nvm or the official nvm Git repository |
| `core` | SQLite CLI and development library, ShellCheck | Ubuntu signed APT packages |
| `go` | Go compiler and standard tools | Official Go archive; release metadata SHA-256 verification |
| `rust` | rustup, stable rustc/Cargo, rustfmt, Clippy | Official rustup binary; upstream SHA-256 verification |
| `jvm` | OpenJDK 21 and Maven | Ubuntu signed APT packages |
| `dotnet` | .NET 10 SDK | Ubuntu 24.04 feed, which supports ARM64 |
| `docker` | Docker Engine, Buildx, Compose v2, bounded local logs | Docker's signed official APT repository |

Ubuntu package versions receive security updates but are not the newest upstream release of every utility. That is intentional for base tools. Language versions are controlled separately.

## Repository layout

```text
.
├── config/
│   ├── gitconfig          # Conservative Git defaults
│   └── shell.sh           # Managed Bash environment
├── scripts/
│   ├── setup.sh           # Modular installer
│   └── verify.sh          # Native smoke tests and version report
├── .editorconfig
├── .gitignore
├── LICENSE
├── Makefile               # plan, setup, lint, and verify targets
└── README.md
```

Convenience commands: `make plan`, `make setup`, `make lint`, and `make verify`.

## Install

Inspect the operations first:

```bash
cd pro-dev-sandbox
./scripts/setup.sh --plan core
./scripts/setup.sh --plan all-languages
```

Install the recommended default:

```bash
./scripts/setup.sh core
source ~/.bashrc
./scripts/verify.sh
```

Add only the runtimes you need:

```bash
./scripts/setup.sh go                 # Go 1.27.5
./scripts/setup.sh rust               # stable Rust, rustfmt, Clippy
./scripts/setup.sh jvm                # OpenJDK 21 + Maven
./scripts/setup.sh dotnet             # .NET 10 SDK
./scripts/setup.sh all-languages      # all four profiles above
./scripts/verify.sh                   # includes native compile/run smoke tests
```

Version overrides are explicit:

```bash
UV_VERSION=0.13.16 ./scripts/setup.sh core
NVM_VERSION=v0.42.0 ./scripts/setup.sh node
GO_VERSION=1.27.5 ./scripts/setup.sh go
RUST_TOOLCHAIN=stable ./scripts/setup.sh rust
```

The installer is idempotent for the selected versions. It preserves existing Node.js and uv installations. For safety, it refuses to replace a different existing Go or non-rustup Rust installation. Go upgrades should follow the official Go replacement procedure before rerunning the profile.

### Docker on a suitable host

```bash
./scripts/setup.sh --plan docker
./scripts/setup.sh docker
sudo docker run --rm hello-world
```

The profile checks for `systemd` and conflicting packages **before** changing the system. It does not remove packages, overwrite an existing `daemon.json`, or add users to the `docker` group. Membership in that group is effectively root access. Prefer rootless Docker or a VM for stronger isolation. Docker-published ports can bypass UFW rules; review Docker's firewall documentation before exposing services.

## Post-install authentication and identity

These steps require user-specific values and are intentionally not automated:

```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
gh auth login
gh auth setup-git
```

Use SSH keys or a credential manager; never put tokens in `.bashrc`, `.envrc`, Git remotes, or repository files. `direnv` requires an explicit `direnv allow` for each changed environment file—review it before allowing it.

## Professional engineering practices (“skills”)

### Reproducible projects

- Node.js: commit `.nvmrc` and the package-manager lockfile; install dependencies with the project's package manager, not globally.
- Python: commit `pyproject.toml` and `uv.lock`; use `uv sync` and `uv run`, not global `pip install`.
- Go: commit `go.mod`/`go.sum`; use the Go version required by the module.
- Rust: commit `Cargo.lock` for applications and use `rust-toolchain.toml` when a project needs a specific toolchain.
- Java: prefer the project's Maven or Gradle wrapper. The system Maven is a bootstrap/fallback, not a replacement for wrapper-pinned builds.
- .NET: use `global.json` when the SDK version must be constrained and commit the dependency lock assets appropriate to the project.

### Quality and debugging

- Run formatter, static analysis, and tests before review. ShellCheck is installed for shell code; language linters belong in project dependencies.
- Use pre-commit for fast local checks and CI for the authoritative result. Hooks must use pinned revisions.
- Use GDB/strace for native failures, language-native debuggers for managed runtimes, and minimal reproductions for regressions.
- Treat warnings, dependency vulnerabilities, and secret scanning as actionable findings; do not suppress them without a documented reason.

### Security and isolation

- Keep untrusted projects in disposable containers/VMs with least privilege and no production credentials.
- Review Dockerfiles and install scripts before execution. Verify release checksums/signatures where available.
- Keep dependencies locked and updated through reviewed pull requests. Do not execute package lifecycle scripts on a privileged host when isolation is available.
- Do not run database, cache, Kubernetes, or cloud services globally by default. Define required services in the project's Compose file or development container.
- Do not forward the host Docker socket into an untrusted development container; it is a host-root boundary crossing.

## Deliberately project-specific tools

“Necessary” depends on the project. Avoid a permanent global pile of rarely used CLIs.

| Need | Add when required | Recommended approach |
|---|---|---|
| PostgreSQL, MySQL, Redis | Project uses the service | Version-pinned Compose service; install only the matching client locally if needed |
| Kubernetes | A project deploys to a cluster | Version-compatible `kubectl`; Helm/Kustomize only if the repository uses them |
| Terraform/OpenTofu | Infrastructure repository exists | Pin the required version and backend/provider locks; never apply from a shared sandbox casually |
| AWS, Azure, Google Cloud | That cloud is used | Official CLI in a per-project environment; short-lived credentials and least privilege |
| TypeScript, ESLint, Prettier, Ruff, pytest | Repository uses them | Locked project development dependencies |
| Trivy, Grype, gitleaks, pip-audit, govulncheck, cargo-audit | Security/CI policy requires them | Pinned pre-commit/CI versions or isolated tools, not an unpinned global bundle |
| GitLab | GitLab repositories require it | `glab` through its official package source |

## Maintenance and recovery

```bash
sudo apt-get update
sudo apt-get upgrade
pipx upgrade uv
uv tool upgrade pre-commit
rustup update
```

- Review changes before upgrading language versions. Record verified versions with `./scripts/verify.sh | tee verified-versions.txt` (the final nonzero status of a failed verification is preserved by Bash `pipefail` only when that option is enabled). This host-specific report is ignored by Git.
- Use `apt-get clean`, `uv cache prune`, and Docker's inspection/cleanup commands only when their cache/data impact is understood. Do not run unattended broad prune commands.
- The setup appends one marked block to `~/.bashrc` and one include to global Git configuration. Remove those entries to disable its defaults; source files live under `~/.config/dev-sandbox` and `~/.config/git/sandbox.inc`.
- No automated uninstaller is supplied: it could remove tools that predated this setup. Remove only packages/profiles you added, after checking their reverse dependencies.

## Official installation and security references

- Ubuntu Noble packages: <https://packages.ubuntu.com/noble/>
- GitHub CLI Linux installation and published key checksum: <https://github.com/cli/cli/blob/HEAD/docs/install_linux.md>
- nvm installation: <https://github.com/nvm-sh/nvm#installing-and-updating>
- uv installation (including isolated pipx installation): <https://docs.astral.sh/uv/getting-started/installation/>
- Go installation: <https://go.dev/doc/install>
- Rust/Cargo installation: <https://doc.rust-lang.org/cargo/getting-started/installation.html>
- .NET on Ubuntu (including ARM64 feed guidance): <https://learn.microsoft.com/en-us/dotnet/core/install/linux-ubuntu-install>
- Docker Engine on Ubuntu: <https://docs.docker.com/engine/install/ubuntu/>
- Docker privileges and logging: <https://docs.docker.com/engine/install/linux-postinstall/>
- pre-commit: <https://pre-commit.com/>
- direnv: <https://direnv.net/>

## License

MIT; see [LICENSE](LICENSE).
