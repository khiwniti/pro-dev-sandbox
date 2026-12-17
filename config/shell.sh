# shellcheck shell=bash
# Sourced by the managed block in ~/.bashrc.

path_prepend() {
  case ":$PATH:" in
    *":$1:"*) ;;
    *) PATH="$1:$PATH" ;;
  esac
}

[[ ! -d "$HOME/.cargo/bin" ]] || path_prepend "$HOME/.cargo/bin"
[[ ! -d /usr/local/go/bin ]] || path_prepend /usr/local/go/bin
[[ ! -d "$HOME/go/bin" ]] || path_prepend "$HOME/go/bin"
path_prepend "$HOME/.local/bin"
export PATH
unset -f path_prepend

export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [[ -s "$NVM_DIR/nvm.sh" ]]; then
  # shellcheck source=/dev/null
  . "$NVM_DIR/nvm.sh"
fi

if command -v direnv >/dev/null 2>&1; then
  eval "$(direnv hook bash)"
fi

export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1
