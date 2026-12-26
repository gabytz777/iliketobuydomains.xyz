#!/bin/sh
# Revenite installer and updater for Linux.
#
#   curl -fsSL https://iliketobuydomains.xyz/revenite.sh | sh
#   curl -fsSL https://iliketobuydomains.xyz/revenite.sh | sh -s -- --uninstall
#
# The Revenite repository is private. Your GitHub account needs access to it:
# log in with `gh auth login`, or set GH_TOKEN to a token that can read it.
#
# It installs the release's ready-built Linux download, or builds the launcher
# from source when the release has none that runs here. It installs for your
# user only, needs no root, and does not download or start the game.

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

need() {
  hint=$1
  shift
  missing=
  for tool in "$@"; do
    has "$tool" || missing="$missing $tool"
  done
  [ -z "$missing" ] || die "Missing:$missing. Install $hint, then run this again."
}

check_tools() {
  need "Node.js 22+ (node, npm), curl, tar and coreutils" curl tar node npm sha256sum
  node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)' ||
    die "Node.js $(node --version) is too old. Install Node.js 22 or newer."
}

find_token() {
  token=${GH_TOKEN:-${GITHUB_TOKEN:-}}
  if [ -z "$token" ] && has gh; then token=$(gh auth token 2>/dev/null || true); fi
  [ -n "$token" ] ||
    die "Revenite is private. Run 'gh auth login' with an account that has access, or set GH_TOKEN, then run this again."
}

unpack() {
  rm -rf "$work/source"
  mkdir "$work/source"
  tar -xzf "$1" -C "$work/source" --strip-components=1
}

build_from_source() {
  need "Rust from https://rustup.rs (cargo) and a C compiler (cc)" cargo cc
  github -o "$work/source.tar.gz" "$API/tarball/$tag" || die "Could not download the source code of $tag."
  unpack "$work/source.tar.gz"
  say "Building the launcher (this can take a few minutes)"
  (cd "$work/source/launcher" && CARGO_TARGET_DIR="$work/target" cargo build --release --locked) ||
    die "The build failed; see the messages above. Nothing was changed."
  cp "$work/target/release/revenite-launcher" "$work/source/"
}

install_revenite() {
  [ "$(uname -m)" = x86_64 ] || die "Revenite needs an x86_64 PC."
  check_tools
  find_token

  if [ -n "$tag" ]; then release_url=$API/releases/tags/$tag; else release_url=$API/releases/latest; fi
  release=$(github "$release_url") ||
    die "Could not find release ${tag:-latest}. Check the version, your connection and that your GitHub account can open $REPO."
  # Tag, then the Linux download's URL and SHA-256 when the release has one.
  # shellcheck disable=SC2016
  fields=$(printf '%s' "$release" | node -e '
    const release = JSON.parse(require("fs").readFileSync(0, "utf8"));
    const asset = release.assets.find((a) => a.name.endsWith("-linux-x86_64.tar.gz") && a.digest);
    console.log([release.tag_name, asset?.url, asset?.digest.replace("sha256:", "")].join(" "));
  ') || die "Could not read the release."
  # shellcheck disable=SC2086 # split on purpose; none of the fields has spaces
  set -- $fields
  tag=$1
  asset_url=${2:-}
  asset_sha=${3:-}

  mkdir -p "$base"
  work=$(mktemp -d "$base/.install-XXXXXX")
  trap 'rm -rf "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  say "Downloading Revenite $tag"
  if [ -z "$asset_url" ]; then
    say "This release has no ready-built Linux download."
    build_from_source
  else
    github -H 'Accept: application/octet-stream' -o "$work/release.tar.gz" "$asset_url" || die "Could not download $tag."
    echo "$asset_sha  $work/release.tar.gz" | sha256sum -c - >/dev/null 2>&1 ||
      die "The download is damaged (wrong SHA-256). Nothing was changed. Run this again."
    unpack "$work/release.tar.gz"
    if ldd "$work/source/revenite-launcher" 2>&1 | grep -q 'not found'; then
      say "The ready-built launcher does not run on this system."
      build_from_source
    fi
  fi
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
