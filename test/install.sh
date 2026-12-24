#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
port=${PORT:-18423}
python3 "$here/test/server.py" "$port" "$work/latest" &
server=$!
trap 'kill "$server"; rm -rf "$work"' EXIT
echo v1.0.0 > "$work/latest"
export UMPTY_BASE="http://127.0.0.1:$port" UMPTY_BIN="$work/bin dir" XDG_DATA_HOME="$work/data"
for _ in $(seq 50); do
  curl --silent --output /dev/null "$UMPTY_BASE/tool/releases/latest" && break
  sleep 0.1
done

run() {
  "${SHELL_UNDER_TEST:-sh}" "$here/install.sh" "$@"
}

expect() {
  if [ "$2" != "$3" ]; then
    echo "FAIL $1: expected '$3', got '$2'" >&2
    exit 1
  fi
  echo "ok $1"
}

refuse() {
  local what=$1
  shift
  if run "$@" > "$work/out" 2>&1; then
    echo "FAIL $what: was accepted" >&2
    exit 1
  fi
  echo "ok $what"
}

run tool > /dev/null
expect "installs the latest version" "$("$UMPTY_BIN/tool")" v1.0.0
expect "installs every program" "$("$UMPTY_BIN/tool-extra")" v1.0.0
expect "does not install other files" "$(find "$UMPTY_BIN" -type f | wc -l | tr -d ' ')" 2
expect "does nothing when up to date" "$(run tool | head -n 1)" "tool v1.0.0 is up to date"

echo v1.1.0 > "$work/latest"
run other@1.0.0 > /dev/null
expect "updates everything" "$(run --update | sort | tr '\n' ',')" "other updated from v1.0.0 to v1.1.0,tool updated from v1.0.0 to v1.1.0,"
expect "runs the new version" "$("$UMPTY_BIN/tool")" v1.1.0
expect "removes a program that was dropped" "$(find "$UMPTY_BIN" -name '*-extra' | wc -l | tr -d ' ')" 0
expect "lists what is installed" "$(run --list | tr '\n' ',')" "other v1.1.0,tool v1.1.0,"
run tool@v1.0.0 > /dev/null
expect "goes back to a named version" "$("$UMPTY_BIN/tool")" v1.0.0

refuse "refuses a wrong checksum" tampered
expect "installs nothing after a wrong checksum" "$(find "$UMPTY_BIN" -name 'tampered*' | wc -l | tr -d ' ')" 0
refuse "refuses a program without releases" missing
refuse "refuses a path as name" ../tool
refuse "refuses a path as version" 'tool@1.0.0/../../x'
refuse "refuses unknown options" --what
echo mine > "$UMPTY_BIN/foreign"
refuse "refuses to overwrite a foreign file" foreign
expect "keeps the foreign file" "$(cat "$UMPTY_BIN/foreign")" mine

printf 'none\ntool-half\n' > "$XDG_DATA_HOME/umpty/tool-half"
echo half > "$UMPTY_BIN/tool-half"
expect "finishes an interrupted installation" "$(run tool-half | head -n 1)" "tool-half v1.1.0 installed in $UMPTY_BIN"
run --remove tool-half > /dev/null

run tool > /dev/null
run other@1.0.0 > /dev/null
printf 'v1.0.0\nmissing\n' > "$XDG_DATA_HOME/umpty/missing"
echo v1.2.0 > "$work/latest"
refuse "reports a program that cannot be updated" --update
expect "updates the others all the same" "$("$UMPTY_BIN/tool")$("$UMPTY_BIN/other")" v1.2.0v1.2.0
rm "$XDG_DATA_HOME/umpty/missing"

mkdir "$work/elsewhere"
UMPTY_BIN="$work/elsewhere" run tool > /dev/null
expect "moves to a directory that is named" "$("$work/elsewhere/tool") $(find "$UMPTY_BIN" -name 'tool' | wc -l | tr -d ' ')" "v1.2.0 0"
echo v1.3.0 > "$work/latest"
run --update > /dev/null
expect "updates where it was installed" "$("$work/elsewhere/tool") $(find "$UMPTY_BIN" -name 'tool' | wc -l | tr -d ' ')" "v1.3.0 0"
rm "$work/elsewhere/tool"
(unset UMPTY_BIN && HOME="$work/home" run tool > /dev/null)
expect "puts back a program that was deleted" "$("$work/elsewhere/tool")" v1.3.0
(unset UMPTY_BIN && HOME="$work/home" run --remove tool > /dev/null)
expect "removes where it was installed" "$(find "$work/elsewhere" -type f | wc -l | tr -d ' ')" 0
run tool > /dev/null
printf 'v1.3.0\ntool\n' > "$XDG_DATA_HOME/umpty/tool"
cd "$work"
UMPTY_BIN=near/ run other > /dev/null
(cd / && unset UMPTY_BIN && run --remove other > /dev/null)
expect "keeps a relative directory where it was" "$(find "$work/near" -type f | wc -l | tr -d ' ')" 0
expect "understands the older state" "$(run tool | head -n 1)" "tool v1.3.0 is up to date"

run --remove tool > /dev/null
expect "removes a program" "$(find "$UMPTY_BIN" -name 'tool*' | wc -l | tr -d ' ')" 0
expect "leaves no temporary files" "$(find "$UMPTY_BIN" -name '.*' -type f | wc -l | tr -d ' ')" 0
