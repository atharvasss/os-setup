#!/usr/bin/env bash
# Bluefin setup. Run AFTER: ujust bluefin-cli
# Usage: chmod +x setup.sh && ./setup.sh   (safe to re-run, adds only)
# Skipped as already provided: Deja Dup, Podman, Distrobox, restic, Flathub,
# kubectl, kind (-dx), and the bluefin-cli tools (rg, yq, tldr, mise, gh...).
set -uo pipefail
[ "$(id -u)" -ne 0 ] || { echo "Run as normal user, not root."; exit 1; }

# ---------------- EDIT HERE ----------------

# GUI apps (Flathub IDs)
FLATPAKS=(
  app.zen_browser.zen
  org.onlyoffice.desktopeditors
)

# Brew CLI tools as "command:formula" (skipped if command exists)
BREW=(
  helm:helm
  k9s:k9s
  kubectx:kubectx
  stern:stern
  kustomize:kustomize
  trivy:trivy
  tofu:opentofu
  hadolint:hadolint
  pre-commit:pre-commit
  jq:jq
  shfmt:shfmt
  shellcheck:shellcheck
  tree:tree
  tmux:tmux
  fzf:fzf
  btop:btop
  uv:uv
  ollama:ollama
)

# sre box: system debugging tools
SRE_NAME="sre"
SRE_IMAGE="docker.io/library/ubuntu:24.04"
SRE_PKGS=(strace stress-ng lsof sysstat iperf mtr-tiny)

# quantum box: study stack with its own HOME
Q_NAME="quantum"
Q_IMAGE="docker.io/library/ubuntu:24.04"
Q_HOME="$HOME/distrobox/quantum"
Q_APT=(python3 python3-pip python3-venv git build-essential graphviz curl)
Q_PIP=(qiskit qiskit-aer jupyterlab numpy scipy matplotlib pylatexenc)

# Keep false on Bluefin-DX (real Docker)
PODMAN_DOCKER_COMPAT=false

# ---------------- NO NEED TO EDIT BELOW ----------------

FAILED=()
run() { "$@" || FAILED+=("$*"); }   # record failures, keep going

# Create a distrobox only if it doesn't exist
make_box() {
  local name="$1" image="$2"; shift 2
  if podman container exists "$name" 2>/dev/null; then
    echo "skip: container $name exists"
  else
    run distrobox create --yes --name "$name" --image "$image" "$@"
  fi
}

echo "==> Flatpak"
if command -v flatpak >/dev/null 2>&1; then
  # Add user Flathub only if no flathub remote exists
  if ! flatpak remotes --columns=name 2>/dev/null | grep -qx flathub; then
    run flatpak remote-add --user --if-not-exists flathub \
      https://dl.flathub.org/repo/flathub.flatpakrepo
  fi
  for app in "${FLATPAKS[@]}"; do
    if flatpak info "$app" >/dev/null 2>&1; then
      echo "skip: $app already installed"
    else
      run flatpak install --user -y flathub "$app"
    fi
  done
else
  FAILED+=("flatpak not found")
fi

echo "==> Brew"
# Load brew if the shell profile hasn't yet
if ! command -v brew >/dev/null 2>&1 && [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
fi
if command -v brew >/dev/null 2>&1; then
  for item in "${BREW[@]}"; do
    cmd="${item%%:*}"        # command name
    formula="${item##*:}"    # brew formula
    if command -v "$cmd" >/dev/null 2>&1; then
      echo "skip: $cmd already present"
    else
      run brew install "$formula"
    fi
  done
else
  FAILED+=("brew not found")
fi

echo "==> Podman socket"
if [ "$PODMAN_DOCKER_COMPAT" = true ]; then
  run systemctl --user enable --now podman.socket
  mkdir -p "$HOME/.config/environment.d"
  echo "DOCKER_HOST=unix://%t/podman/podman.sock" > "$HOME/.config/environment.d/90-podman.conf"
else
  echo "skip: compat disabled"
fi

echo "==> Distrobox"
if command -v distrobox >/dev/null 2>&1; then
  # sre
  make_box "$SRE_NAME" "$SRE_IMAGE"
  run distrobox enter "$SRE_NAME" -- bash -c \
    "sudo apt-get update && sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y ${SRE_PKGS[*]}"

  # quantum (separate HOME keeps host home clean)
  mkdir -p "$Q_HOME"
  make_box "$Q_NAME" "$Q_IMAGE" --home "$Q_HOME"
  run distrobox enter "$Q_NAME" -- bash -c \
    "sudo apt-get update && sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y ${Q_APT[*]}"
  # --break-system-packages is fine in this dedicated container (PEP 668)
  run distrobox enter "$Q_NAME" -- bash -c \
    "pip install --user --break-system-packages --upgrade ${Q_PIP[*]}"
else
  FAILED+=("distrobox not found")
fi

echo
if [ "${#FAILED[@]}" -eq 0 ]; then
  echo "Done. Try: distrobox enter $Q_NAME"
else
  echo "Finished with problems. Failed steps:"
  printf '  - %s\n' "${FAILED[@]}"
  exit 1
fi
