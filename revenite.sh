#!/bin/sh
# Revenite installer and updater for Linux.
#
#   curl -fsSL https://gabytz777.github.io/iliketobuydomains.xyz/revenite.sh | sh
#   curl -fsSL https://gabytz777.github.io/iliketobuydomains.xyz/revenite.sh | sh -s -- --uninstall
#
# The Revenite repository is private. Your GitHub account needs access to it:
# log in with `gh auth login`, or set GH_TOKEN to a token that can read it.
#
# It builds the launcher from the release's source code and installs it for
# your user only. It needs no root and does not download or start the game.

set -eu

REPO=gabytz777/revenite
API=https://api.github.com/repos/$REPO
# What belongs to a release. Everything else in the app folder is yours
# (.local, .env) and is never touched.
ITEMS="revenite-launcher src tools docs package.json .env.example README.md LICENSE setup-core.sh"

say() { printf '[revenite] %s\n' "$*"; }
die() { printf '[revenite] %s\n' "$*" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'HELP'
Revenite installer for Linux

  --version <tag>   Install this release, for example v0.1.3 (default: latest)
  --uninstall       Remove Revenite, but keep your settings and accounts
  --help            Show this help

GH_TOKEN            GitHub token to use instead of the gh login
HELP
}

# curl with the token on stdin, so that it never shows up in the process list.
# curl does not pass the header on when GitHub redirects to another host.
github() {
  printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -fsSL --proto '=https' --retry 3 -K - "$@"
}

# Quote a value for the shell script that this installer writes.
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

uninstall() {
  for item in $ITEMS; do rm -rf "${app:?}/$item"; done
  rm -f "$bin" "$desktop" "$icon"
  rmdir "$app" "$base" 2>/dev/null || true
  say "Revenite is removed."
  if [ -d "$base" ]; then say "Your settings, accounts and Core-Backend are still in $base"; fi
}

check_tools() {
  missing=
  for tool in curl tar node npm cargo cc; do
    has "$tool" || missing="$missing $tool"
  done
  if [ -n "$missing" ]; then
    die "Missing:$missing. Install Node.js 22+ (node, npm), Rust from https://rustup.rs (cargo) and a C compiler (cc), then run this again."
  fi
  node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)' ||
    die "Node.js $(node --version) is too old. Install Node.js 22 or newer."
}

find_token() {
  token=${GH_TOKEN:-${GITHUB_TOKEN:-}}
  if [ -z "$token" ] && has gh; then token=$(gh auth token 2>/dev/null || true); fi
  [ -n "$token" ] ||
    die "Revenite is private. Run 'gh auth login' with an account that has access, or set GH_TOKEN, then run this again."
}

install_revenite() {
  [ "$(uname -m)" = x86_64 ] || die "Revenite needs an x86_64 PC."
  check_tools
  find_token

  if [ -z "$tag" ]; then
    release=$(github "$API/releases/latest") ||
      die "Could not read the latest release. Check your connection and that your GitHub account can open $REPO."
    tag=$(printf '%s' "$release" |
      node -p 'JSON.parse(require("fs").readFileSync(0, "utf8")).tag_name') || die "Could not read the latest release."
  fi

  mkdir -p "$base"
  work=$(mktemp -d "$base/.install-XXXXXX")
  trap 'rm -rf "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  say "Downloading Revenite $tag"
  github -o "$work/source.tar.gz" "$API/tarball/$tag" ||
    die "Could not download $tag. Check the version and that your GitHub account can open $REPO."
  mkdir "$work/source"
  tar -xzf "$work/source.tar.gz" -C "$work/source" --strip-components=1

  say "Building the launcher (this can take a few minutes)"
  (cd "$work/source/launcher" && CARGO_TARGET_DIR="$work/target" cargo build --release --locked) ||
    die "The build failed; see the messages above. Nothing was changed."
  cp "$work/target/release/revenite-launcher" "$work/source/"
  for item in $ITEMS; do
    [ -e "$work/source/$item" ] || die "Release $tag has no $item. Nothing was changed."
  done

  mkdir -p "$app" "$(dirname "$bin")" "$(dirname "$desktop")" "$(dirname "$icon")"
  for item in $ITEMS; do
    rm -rf "${app:?}/$item"
    mv "$work/source/$item" "$app/$item"
  done
  cp "$work/source/launcher/assets/icon.png" "$icon"

  # Menus often start programs without the PATH that nvm and others set up.
  {
    echo '#!/bin/sh'
    echo "PATH=$(quote "$(dirname "$(command -v node)")"):\$PATH"
    echo "REVENITE_ROOT=$(quote "$app")"
    echo 'export PATH REVENITE_ROOT'
    # shellcheck disable=SC2016
    echo 'cd "$REVENITE_ROOT" && exec ./revenite-launcher "$@"'
  } >"$bin"
  chmod 755 "$bin"
  cat >"$desktop" <<ENTRY
[Desktop Entry]
Type=Application
Name=Revenite
Exec="$bin"
Icon=$icon
Categories=Game;
ENTRY

  say "Revenite $tag is installed. Start it from your app menu, or run: $bin"
  case ":$PATH:" in
    *":$(dirname "$bin"):"*) ;;
    *) say "To run it as just 'revenite', add $(dirname "$bin") to your PATH." ;;
  esac
  # The launcher loads this at run time, so the build does not notice when it is missing.
  if libs=$(PATH="$PATH:/usr/sbin:/sbin" ldconfig -p 2>/dev/null); then
    case $libs in
      *libxkbcommon-x11.so*) ;;
      *) say "Warning: libxkbcommon-x11 is missing and the launcher needs it on X11. Install libxkbcommon-x11-0 (Debian, Ubuntu) or libxkbcommon-x11 (Fedora, Arch)." ;;
    esac
  fi
  say "First time? You need your own Fortnite 3.5.1 build. Download the Core files with:"
  say "  \"$app/setup-core.sh\" --build=<your 3.5.1 folder>"
  say "Then set up Proton as described in $app/docs/LINUX.md"
}

# Everything runs from here, so a download that stops halfway does nothing.
main() {
  tag=
  action=install_revenite
  while [ $# -gt 0 ]; do
    case $1 in
      --version) [ $# -ge 2 ] || die "--version needs a tag."; tag=$2; shift ;;
      --uninstall) action=uninstall ;;
      -h | --help) usage; exit 0 ;;
      *) usage >&2; die "Unknown option: $1" ;;
    esac
    shift
  done

  [ "$(uname -s)" = Linux ] || die "This installer is for Linux."
  [ "$(id -u)" != 0 ] || [ -n "${REVENITE_ALLOW_ROOT:-}" ] ||
    die "Do not run this as root or with sudo. It installs for your own user."
  [ -n "${HOME:-}" ] || die "HOME is not set."

  data=${XDG_DATA_HOME:-$HOME/.local/share}
  base=$data/revenite
  app=$base/app
  bin=$HOME/.local/bin/revenite
  desktop=$data/applications/revenite.desktop
  icon=$data/icons/hicolor/192x192/apps/revenite.png
  "$action"
}

main "$@"
