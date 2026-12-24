#!/bin/sh
set -eu

base=${UMPTY_BASE:-https://github.com/umpty}
bin=${UMPTY_BIN:-$HOME/.local/bin}
while [ "${bin%/}" != "$bin" ] && [ "$bin" != / ]; do
  bin=${bin%/}
done
case "$bin" in
  /*) ;;
  *) bin=$PWD/$bin ;;
esac
state=${XDG_DATA_HOME:-$HOME/.local/share}/umpty
protocol=${base%%:*}

usage() {
  cat <<'TEXT'
usage: install.sh <name>[@<version>]...
       install.sh --update
       install.sh --list
       install.sh --remove <name>...

Installs umpty programs into ~/.local/bin, or into $UMPTY_BIN.
Installing a program again updates it. --update updates all of them.
TEXT
}

fail() {
  echo "install: $1" >&2
  exit 1
}

fetch() {
  if command -v curl > /dev/null; then
    curl --proto "=$protocol" --fail --silent --show-error --location --retry 3 --output "$2" "$1"
  else
    wget --quiet --tries 3 --output-document "$2" "$1"
  fi
}

latest() {
  if command -v curl > /dev/null; then
    url=$(curl --proto "=$protocol" --fail --silent --location --retry 3 --output /dev/null --write-out '%{url_effective}' "$base/$1/releases/latest") ||
      return 1
  else
    url=$(wget --server-response --spider "$base/$1/releases/latest" 2>&1 | awk 'tolower($1) == "location:" { url = $2 } END { print url }')
  fi
  case "$url" in
    */releases/tag/v*) echo "${url##*/}" ;;
    *) return 1 ;;
  esac
}

digest() {
  if command -v sha256sum > /dev/null; then
    sha256sum "$1" | cut -d ' ' -f 1
  else
    shasum -a 256 "$1" | cut -d ' ' -f 1
  fi
}

platform() {
  case "$(uname -s)" in
    Linux) os=linux ;;
    Darwin) os=macos ;;
    *) fail "this system is not supported here. On Windows use install.ps1" ;;
  esac
  case "$(uname -m)" in
    x86_64 | amd64) arch=x86_64 ;;
    arm64 | aarch64) arch=aarch64 ;;
    *) fail "no builds for $(uname -m)" ;;
  esac
  if [ "$os" = macos ] && [ "$(sysctl -n sysctl.proc_translated 2> /dev/null || echo 0)" = 1 ]; then
    arch=aarch64
  fi
}

installed() {
  current=none
  place=
  if [ -f "$state/$1" ]; then
    current=$(sed -n 1p "$state/$1")
    case "$current" in
      *" "*) place=${current#* } ;;
      *) place=$bin ;;
    esac
    current=${current%% *}
  fi
}

intact() {
  sed 1d "$state/$1" | while IFS= read -r program; do
    [ -f "$place/$program" ] || return 1
  done
}

owned() {
  [ -f "$state/$1" ] && sed 1d "$state/$1" | grep -qxF -- "$2"
}

install_one() {
  name=${1%%@*}
  case "$name" in
    "" | *[!a-z0-9-]* | -*) fail "not a program name: $name" ;;
  esac
  case "$1" in
    *@*) tag=${1#*@}; tag=v${tag#v} ;;
    *) tag=$(latest "$name") || fail "found no release of $name" ;;
  esac
  case "$tag" in
    v*[!A-Za-z0-9.+-]* | *..*) fail "not a version: $tag" ;;
  esac
  installed "$name"
  target=$place
  if [ -z "$target" ] || { [ -n "${UMPTY_BIN:-}" ] && [ "$2" = install ]; }; then
    target=$bin
  fi
  if [ "$current" = "$tag" ] && [ "$place" = "$target" ] && intact "$name"; then
    echo "$name $tag is up to date"
    return
  fi

  release="$base/$name/releases/download/$tag"
  work="$scratch/$name"
  mkdir -p "$work"
  fetch "$release/checksums.txt" "$work/checksums.txt" || fail "$name $tag has no checksums"
  archive=
  for candidate in "$name-$tag-$os-$arch" "$name-$tag-$os-universal"; do
    expected=$(awk -v file="$candidate.tar.gz" '{ name = $2; sub(/^\*/, "", name); if (name == file) print $1 }' "$work/checksums.txt")
    if [ -n "$expected" ]; then
      archive=$candidate
      break
    fi
  done
  [ -n "$archive" ] || fail "$name $tag has no build for $os on $arch"
  fetch "$release/$archive.tar.gz" "$work/archive.tar.gz" || fail "could not download $archive.tar.gz"
  [ "$(digest "$work/archive.tar.gz")" = "$expected" ] || fail "the checksum of $archive.tar.gz does not match"
  tar -xzf "$work/archive.tar.gz" -C "$work" "$archive"

  mkdir -p "$target" "$state"
  echo "$tag $target" > "$work/state"
  for file in "$work/$archive"/*; do
    if [ -f "$file" ] && [ ! -L "$file" ] && [ -x "$file" ]; then
      basename "$file" >> "$work/state"
    fi
  done
  [ "$(wc -l < "$work/state")" -gt 1 ] || fail "$archive.tar.gz holds no program"
  sed 1d "$work/state" > "$work/programs"
  while IFS= read -r program; do
    if [ -e "$target/$program" ] && ! { [ "$place" = "$target" ] && owned "$name" "$program"; }; then
      fail "$target/$program exists and was not installed by this script"
    fi
  done < "$work/programs"
  {
    echo "$current $target"
    cat "$work/programs"
    if [ -n "$place" ]; then
      sed 1d "$state/$name"
    fi
  } > "$work/claim"
  cp "$work/claim" "$state/.$name.new"
  mv -f "$state/.$name.new" "$state/$name"
  while IFS= read -r program; do
    cp "$work/$archive/$program" "$target/.$program.new"
    chmod 755 "$target/.$program.new"
    mv -f "$target/.$program.new" "$target/$program"
  done < "$work/programs"
  if [ -n "$place" ]; then
    sed 1d "$work/claim" | while IFS= read -r program; do
      if [ "$place" != "$target" ] || ! grep -qxF -- "$program" "$work/programs"; then
        rm -f -- "$place/$program"
      fi
    done
  fi
  cp "$work/state" "$state/.$name.new"
  mv -f "$state/.$name.new" "$state/$name"
  if [ "$current" = none ] || [ "$current" = "$tag" ]; then
    echo "$name $tag installed in $target"
  else
    echo "$name updated from $current to $tag"
  fi
}

remove_one() {
  case "$1" in
    "" | *[!a-z0-9-]* | -*) fail "not a program name: $1" ;;
  esac
  [ -f "$state/$1" ] || fail "$1 is not installed"
  installed "$1"
  sed 1d "$state/$1" | while IFS= read -r program; do
    rm -f -- "$place/$program"
  done
  rm -f -- "$state/$1"
  echo "$1 removed"
}

main() {
  if [ $# -eq 0 ]; then
    usage >&2
    exit 2
  fi
  case "$1" in
    -h | --help) usage; exit 0 ;;
    --list)
      for file in "$state"/*; do
        [ -f "$file" ] && echo "$(basename "$file") $(sed -n '1s/ .*//;1p' "$file")"
      done
      exit 0
      ;;
    --remove)
      shift
      [ $# -gt 0 ] || { usage >&2; exit 2; }
      for name in "$@"; do remove_one "$name"; done
      exit 0
      ;;
  esac

  command -v curl > /dev/null || command -v wget > /dev/null || fail "needs curl or wget"
  platform
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  if [ "$1" = --update ]; then
    found=false
    failed=0
    for file in "$state"/*; do
      if [ -f "$file" ]; then
        found=true
        set +e
        (
          set -e
          install_one "$(basename "$file")" update
        )
        # shellcheck disable=SC2181 # testing the subshell itself would switch off its set -e
        [ $? -eq 0 ] || failed=1
        set -e
      fi
    done
    [ "$found" = true ] || echo "nothing is installed"
    exit "$failed"
  fi
  for name in "$@"; do
    case "$name" in
      -*) usage >&2; exit 2 ;;
    esac
  done
  for name in "$@"; do install_one "$name" install; done

  case ":$PATH:" in
    *":$target:"*) ;;
    *) echo "Add $target to your PATH to run it by name." ;;
  esac
}

main "$@"
