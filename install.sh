#!/usr/bin/env sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

usage() {
  cat <<EOF
Usage: ./install.sh [--skill | --nvim | --all]

Options:
  --skill   Install skills/nexus/SKILL.md into detected agent skill directories
  --nvim    Copy nvim/lua/nexus into ~/.config/nvim/lua/nexus
  --all     Install both skill and Neovim module (default)
EOF
}

install_skill() {
  installed=0
  for base in "$HOME/.gemini/config/skills" "$HOME/.claude/skills" "$HOME/.agents/skills"; do
    parent=$(dirname "$base")
    if [ -d "$parent" ]; then
      mkdir -p "$base/nexus"
      cp "$ROOT_DIR/skills/nexus/SKILL.md" "$base/nexus/SKILL.md"
      echo "Installed skill -> $base/nexus/SKILL.md"
      installed=1
    fi
  done
  if [ "$installed" -eq 0 ]; then
    mkdir -p "$HOME/.gemini/config/skills/nexus"
    cp "$ROOT_DIR/skills/nexus/SKILL.md" "$HOME/.gemini/config/skills/nexus/SKILL.md"
    echo "Installed skill -> $HOME/.gemini/config/skills/nexus/SKILL.md"
  fi
}

install_nvim() {
  dest="$HOME/.config/nvim/lua/nexus"
  mkdir -p "$dest"
  cp "$ROOT_DIR"/nvim/lua/nexus/*.lua "$dest/"
  echo "Installed Neovim module -> $dest"
}

mode="${1:---all}"
case "$mode" in
  --skill)
    install_skill
    ;;
  --nvim)
    install_nvim
    ;;
  --all)
    install_skill
    install_nvim
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
