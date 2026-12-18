#!/usr/bin/env bash
# ============================================================
# Bluefin workstation setup - ONE file, edit the lists below.
# Run as normal user:  ./setup.sh     (safe to re-run)
#
#   Flatpak   -> GUI apps
#   Brew      -> CLI tools (host stays clean, no rpm-ostree layering)
#   Distrobox -> Ubuntu container for tools needing raw system access
#
# Adds only; removing a line does NOT uninstall the tool.
# A failed install is reported at the end instead of stopping the run.
# ============================================================
set -uo pipefail
[ "$(id -u)" -ne 0 ] || { echo "Run as normal user, not root."; exit 1; }

# ------------------- EDIT HERE: add/remove lines -------------------

# GUI apps (Flathub IDs)
FLATPAKS=(
  app.zen_browser.zen
  org.onlyoffice.desktopeditors
  org.gnome.DejaDup
  org.gnome.seahorse.Application
  # io.podman_desktop.PodmanDesktop        # uncomment if NOT on Bluefin-DX
  # com.mattjakeman.ExtensionManager       # uncomment if not already installed
)

# Brew CLI tools as "command:formula" (skipped if command already exists)
BREW=(
  kubectl:kubernetes-cli
  helm:helm
  k9s:k9s
  kind:kind
  trivy:trivy
  tofu:opentofu
  jq:jq
  yq:yq
  rg:ripgrep
  shfmt:shfmt
  shellcheck:shellcheck
  tldr:tealdeer              # command is tldr, formula is tealdeer
  tree:tree
  tmux:tmux
  restic:restic
)

# Ubuntu distrobox (apt package names)
DISTROBOX_NAME="sre"
DISTROBOX_IMAGE="docker.io/library/ubuntu:24.04"
DISTROBOX_PKGS=(
  strace
  stress-ng
  lsof
  sysstat
  iperf
  mtr-tiny                   # CLI-only mtr (command is still: mtr)
)

# Point DOCKER_HOST at Podman? Set to false if you use real Docker (Bluefin-DX).
PODMAN_DOCKER_COMPAT=true

# ------------------- NO NEED TO EDIT BELOW -------------------

FAILED=()
run() { "$@" || FAILED+=("$*"); }

echo "==> Flatpak"
if command -v flatpak >/dev/null 2>&1; then
  run flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  for app in "${FLATPAKS[@]}"; do
    flatpak info "$app" >/dev/null 2>&1 || run flatpak install --user -y flathub "$app"
  done
else
  FAILED+=("flatpak not found")
fi

echo "==> Brew"
if ! command -v brew >/dev/null 2>&1 && [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
fi
if command -v brew >/dev/null 2>&1; then
  for item in "${BREW[@]}"; do
    cmd="${item%%:*}"; formula="${item##*:}"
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
run systemctl --user enable --now podman.socket
if [ "$PODMAN_DOCKER_COMPAT" = true ]; then
  mkdir -p "$HOME/.config/environment.d"
  echo "DOCKER_HOST=unix://%t/podman/podman.sock" > "$HOME/.config/environment.d/90-podman.conf"
fi

echo "==> Distrobox: $DISTROBOX_NAME (Ubuntu)"
if command -v distrobox >/dev/null 2>&1; then
  if ! podman container exists "$DISTROBOX_NAME" 2>/dev/null; then
    run distrobox create --yes --name "$DISTROBOX_NAME" --image "$DISTROBOX_IMAGE"
  fi
  run distrobox enter "$DISTROBOX_NAME" -- bash -c \
    "sudo apt-get update && sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y ${DISTROBOX_PKGS[*]}"
else
  FAILED+=("distrobox not found")
fi

echo
if [ "${#FAILED[@]}" -eq 0 ]; then
  echo "Done. Log out and back in so DOCKER_HOST applies everywhere."
else
  echo "Finished with problems. Failed steps:"
  printf '  - %s\n' "${FAILED[@]}"
  exit 1
fi
