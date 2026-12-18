#!/usr/bin/env bash
# shell-s2 test suite. No network. One file, no framework.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
U="$ROOT/u"
TMP=$(mktemp -d 2>/dev/null || mktemp -d -t shell-s2)
trap 'rm -rf "$TMP"' EXIT
export U_DIR="$TMP/state"
export TZ=UTC
unset U_GIT_USER U_CLONE_DIR
export U_CPO_FILE="$TMP/cpo.list"
mkdir -p "$U_DIR"

PASS=0
FAIL=0

ok() { PASS=$((PASS + 1)); }
bad() {
  FAIL=$((FAIL + 1))
  printf 'FAIL: %s\n' "$*" >&2
}

check_rc() {
  local desc=$1 want=$2
  shift 2
  "$@" >"$TMP/out" 2>"$TMP/err"
  local got=$?
  if [ "$got" -eq "$want" ]; then
    ok
  else
    bad "$desc (rc $got, want $want)"
    sed 's/^/  /' "$TMP/err" >&2
  fi
}

check_out() {
  local desc=$1 want=$2
  shift 2
  local got
  got=$(U_DIR="$U_DIR" "$@" 2>/dev/null)
  if [ "$got" = "$want" ]; then
    ok
  else
    bad "$desc (got [$got], want [$want])"
  fi
}

check_contains() {
  local desc=$1 needle=$2
  shift 2
  local got
  got=$(U_DIR="$U_DIR" "$@" 2>/dev/null)
  case "$got" in
    *"$needle"*) ok ;;
    *) bad "$desc (missing [$needle])" ;;
  esac
}

check_not_contains() {
  local desc=$1 needle=$2
  shift 2
  local got
  got=$(U_DIR="$U_DIR" "$@" 2>/dev/null)
  case "$got" in
    *"$needle"*) bad "$desc (unexpected [$needle])" ;;
    *) ok ;;
  esac
}

# --- syntax and identity ---------------------------------------------------
check_rc "bash -n u" 0 bash -n "$U"
check_rc "bash -n setup.sh" 0 bash -n "$ROOT/setup.sh"
check_out "version" "2.7.4" "$U" version
check_out "version json" '{"name":"u","version":"2.7.4"}' "$U" --json version
check_rc "help" 0 "$U" help
check_contains "help legend" "daily command" "$U" help
check_rc "help unknown" 2 "$U" help nope
check_rc "unknown command" 2 "$U" nope
check_rc "self test" 0 "$U" _selftest

# --- catalog and api.yaml parity -------------------------------------------
check_rc "commands all" 0 "$U" commands --all
bad_lines=$("$U" commands --all | awk -F'\t' 'NF != 4')
if [ -z "$bad_lines" ]; then ok; else bad "commands TSV has malformed rows"; fi
check_not_contains "debug hidden by default" "_ED" "$U" commands
check_contains "debug shown with --all" "_ED" "$U" commands --all
check_contains "help --all shows debug" "_selftest" "$U" help --all

"$U" commands --all | cut -f1 | sort >"$TMP/catalog"
sed -n 's/^  - name: //p' "$ROOT/api.yaml" | sort >"$TMP/api"
if diff -q "$TMP/catalog" "$TMP/api" >/dev/null 2>&1; then
  ok
else
  bad "api.yaml does not match the command catalog"
  diff -u "$TMP/catalog" "$TMP/api" >&2 || true
fi

"$U" commands --all | awk -F'\t' '$3 == 1 { print $1 }' | sort >"$TMP/heavy-catalog"
awk '/^  - name: / { n = $3 } /^    heavy: true/ { print n }' "$ROOT/api.yaml" | sort >"$TMP/heavy-api"
if diff -q "$TMP/heavy-catalog" "$TMP/heavy-api" >/dev/null 2>&1; then
  ok
else
  bad "api.yaml heavy flags do not match the catalog"
  diff -u "$TMP/heavy-catalog" "$TMP/heavy-api" >&2 || true
fi

while IFS=$'\t' read -r name _group _heavy _summary; do
  check_rc "help for $name" 0 "$U" "$name" --help
done < <("$U" commands --all)

# --- predicates and text ---------------------------------------------------
check_rc "has cmd sh" 0 "$U" has cmd sh
check_rc "has cmd missing" 1 "$U" has cmd no-such-command-xyz
check_rc "has env HOME" 0 "$U" has env HOME
check_rc "has env missing" 1 "$U" has env U_NO_SUCH_ENV_XYZ
check_out "env value" "$HOME" "$U" env HOME
check_out "env default" "fallback" "$U" env U_NO_SUCH_ENV_XYZ fallback

check_rc "str eq" 0 "$U" str eq a a
check_rc "str neq" 1 "$U" str eq a b
check_rc "str contains" 0 "$U" str contains "hello world" "lo wo"
check_rc "str num" 0 "$U" str num 123
check_rc "str not num" 1 "$U" str num 12a
check_out "str replace" "bbbc" "$U" str replace aaac a b
check_out "str upper" "ABC" "$U" str upper abc
check_out "str trim" "abc" "$U" str trim "  abc  "
check_out "str len" "3" "$U" str len abc

# --- date, base64, calc ----------------------------------------------------
check_out "date epoch 0" "0" "$U" date epoch 0
check_out "date show" "1970-01-01" "$U" date show 0 "%Y-%m-%d"
check_out "date plain parse" "1795608000" "$U" date epoch "2026_11_25_12_00_00"
check_out "date age" "31622400" "$U" date age 2020-01-01 2021-01-01
check_rc "date older true" 0 "$U" date older 2020-01-01 2021-01-01
check_rc "date older false" 1 "$U" date older 2021-01-01 2020-01-01
check_rc "date bad input" 2 "$U" date epoch "not-a-date"
check_out "b64 encode" "aGVsbG8=" "$U" b64 hello
check_out "b64 decode" "hello" "$U" b64 --decode aGVsbG8=
encoded=$(printf "hello" | "$U" b64)
if [ "$encoded" = "aGVsbG8=" ]; then ok; else bad "b64 stdin ($encoded)"; fi
decoded=$(printf "aGVsbG8=" | "$U" b64 --decode)
if [ "$decoded" = "hello" ]; then ok; else bad "b64 stdin decode ($decoded)"; fi
check_out "calc" "7" "$U" calc "1+2*3"
check_out "calc decimal" "2.5" "$U" calc "10/4"
check_rc "calc injection" 2 "$U" calc "1;rm -rf /"
uuid=$("$U" uuid)
case "$uuid" in
  ????????-????-????-????-????????????) ok ;;
  *) bad "uuid shape ($uuid)" ;;
esac

# --- filesystem ------------------------------------------------------------
check_rc "find content" 0 "$U" find "U_VERSION" "$U"
check_contains "find content line" 'U_VERSION="2.7.4"' "$U" find "U_VERSION" "$U"
check_rc "find no match" 1 "$U" find "no_such_string_xyz_123" "$U"
check_rc "find name" 0 "$U" find --name "u" "$ROOT"
check_rc "stat" 0 "$U" stat "$U"
check_contains "stat path" "$U" "$U" stat "$U"
if command -v python3 >/dev/null 2>&1; then
  if "$U" stat --json "$U" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["bytes"] > 0' 2>/dev/null; then
    ok
  else
    bad "stat --json is not valid JSON"
  fi
fi

mkdir -p "$TMP/work"
printf 'hello\n' >"$TMP/work/a.txt"
put=$("$U" trash "$TMP/work/a.txt")
id=${put%%$'\t'*}
case "$put" in
  *"$TMP/work/a.txt") ok ;;
  *) bad "trash receipt ($put)" ;;
esac
if [ ! -f "$TMP/work/a.txt" ]; then ok; else bad "trash did not move the file"; fi
check_contains "trash ls" "$id" "$U" trash ls
check_rc "trash undo" 0 "$U" trash undo "$id"
if [ -f "$TMP/work/a.txt" ]; then ok; else bad "trash undo did not restore the file"; fi
check_rc "trash undo missing" 1 "$U" trash undo "$id"
check_rc "trash protected path" 1 "$U" trash /

printf 'x\n' >"$TMP/work/b.txt"
"$U" trash "$TMP/work/b.txt" >/dev/null
check_rc "trash clean" 0 "$U" trash clean 0 --yes
check_out "trash empty after clean" "" "$U" trash ls

# default and short trash actions
printf 's\n' >"$TMP/work/c.txt"
"$U" trash "$TMP/work/c.txt" >/dev/null
check_rc "trash default list" 0 "$U" trash
check_rc "trash u no id" 0 "$U" trash u
if [ -f "$TMP/work/c.txt" ]; then ok; else bad "trash u did not restore"; fi
"$U" trash "$TMP/work/c.txt" >/dev/null
check_rc "trash d no id" 0 "$U" trash d
if [ ! -f "$TMP/work/c.txt" ]; then ok; else bad "trash d did not delete"; fi

if "$U" recent 60 5 --base "$TMP/work" >/dev/null 2>&1; then ok; else bad "recent"; fi

# --- clipboard files and recorded copy ------------------------------------
check_rc "cpf usage" 2 "$U" cpf
check_rc "cpf missing" 1 "$U" cpf "$TMP/no-such-file"
printf 'clip\n' >"$TMP/clip.txt"
if [ "$(uname -s 2>/dev/null)" = Darwin ] && command -v osascript >/dev/null 2>&1; then
  mkdir -p "$TMP/clipbin"
  printf '#!/bin/sh\nexit 0\n' >"$TMP/clipbin/osascript"
  chmod +x "$TMP/clipbin/osascript"
  check_rc "cpf fake clipboard" 0 env PATH="$TMP/clipbin:$PATH" "$U" cpf "$TMP/clip.txt"
fi

mkdir -p "$TMP/cpo/src/dir" "$TMP/cpo/dest"
printf 'one\n' >"$TMP/cpo/src/a.txt"
printf 'alpha\n' >"$TMP/cpo/src/dir/b.txt"
check_contains "cpo record" "a.txt" "$U" cpo r "$TMP/cpo/src/a.txt" "$TMP/cpo/src/dir"
check_contains "cpo list" "dir" "$U" cpo l
check_rc "cpo copy file" 0 "$U" cpo t 0 "$TMP/cpo/dest"
check_out "cpo copied content" "one" cat "$TMP/cpo/dest/a.txt"
printf 'two\n' >"$TMP/cpo/src/a.txt"
check_rc "cpo conflict skip" 1 "$U" cpo t 0 "$TMP/cpo/dest"
check_out "cpo conflict kept old" "one" cat "$TMP/cpo/dest/a.txt"
check_rc "cpo force" 0 "$U" cpo t 0 "$TMP/cpo/dest" --force
check_out "cpo force new" "two" cat "$TMP/cpo/dest/a.txt"
check_rc "cpo copy dir" 0 "$U" cpo t 1 "$TMP/cpo/dest"
if [ -f "$TMP/cpo/dest/dir/b.txt" ]; then ok; else bad "cpo directory copy"; fi
check_rc "cpo delete 0" 0 "$U" cpo d 0
check_contains "cpo one left" "dir" "$U" cpo l
check_rc "cpo delete picked" 0 "$U" cpo d
check_out "cpo empty" "" "$U" cpo l
check_rc "cpo bad index" 1 "$U" cpo t 9 "$TMP/cpo/dest"

# --- syscheck ----------------------------------------------------------------
check_rc "syscheck help" 0 "$U" syscheck --help
check_contains "syscheck help tmp" "/tmp/syscheck-report" "$U" syscheck --help
SCROOT="$TMP/syscheck"
mkdir -p "$SCROOT/proc/123" "$SCROOT/proc/net" "$SCROOT/bin"
CID=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
printf '0::/docker/%s\n' "$CID" >"$SCROOT/proc/123/cgroup"
printf '123 (myproc) S 1 123 123 0 -1 4194560 0 0 0 0 100 50 0 0 20 0 1 0 1000 1000 100 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n' >"$SCROOT/proc/123/stat"
printf '1000 100 0 0 0 0 0\n' >"$SCROOT/proc/123/statm"
printf 'read_bytes: 1048576\nwrite_bytes: 2097152\n' >"$SCROOT/proc/123/io"
printf 'myproc\000--flag\000' >"$SCROOT/proc/123/cmdline"
printf 'cpu  100 0 100 800 0 0 0 0 0 0\n' >"$SCROOT/proc/stat"
printf 'MemTotal: 8388608 kB\nMemAvailable: 4194304 kB\nSwapTotal: 2097152 kB\nSwapFree: 1048576 kB\n' >"$SCROOT/proc/meminfo"
printf '0.50 0.40 0.30 1/100 123\n' >"$SCROOT/proc/loadavg"
printf 'processor : 0\nprocessor : 1\n' >"$SCROOT/proc/cpuinfo"
printf '8 0 sda 1 0 2048 0 2 0 4096 0 0 0 0\n' >"$SCROOT/proc/diskstats"
printf 'Inter-|   Receive                                                |  Transmit\n face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  eth0: 1048576 10 0 0 0 0 0 0 2097152 20 0 0 0 0 0 0\n' >"$SCROOT/proc/net/dev"
cat >"$SCROOT/bin/docker" <<EOF
#!/bin/sh
case "\$1" in
  ps) echo "$CID" ;;
  inspect) echo "$CID /web 123" ;;
esac
EOF
chmod +x "$SCROOT/bin/docker"
check_rc "syscheck linux fake" 0 env TMPDIR="$SCROOT" SYSCHECK_OS=Linux SYSCHECK_PROC="$SCROOT/proc" SYSCHECK_DOCKER_CMD="$SCROOT/bin/docker" SYSCHECK_REPORT="$SCROOT/report.txt" SYSCHECK_CPU_TOTAL_MAX=100 SYSCHECK_MEM_TOTAL_MAX=100 SYSCHECK_SWAP_MAX=100 SYSCHECK_LOAD_PER_CORE_MAX=999 SYSCHECK_ZOMBIE_MAX=999 SYSCHECK_DISK_UTIL_MAX=100 SYSCHECK_DISK_DEV_READ_MB_MAX=9999 SYSCHECK_DISK_DEV_WRITE_MB_MAX=9999 SYSCHECK_DISK_PROC_READ_MB_MAX=9999 SYSCHECK_DISK_PROC_WRITE_MB_MAX=9999 SYSCHECK_DISK_SPACE_MAX=100 SYSCHECK_NET_MB_MAX=9999 SYSCHECK_GPU_UTIL_MAX=100 SYSCHECK_GPU_MEM_MAX=100 "$U" syscheck --interval 1 --top 5
check_contains "syscheck docker name" "web" cat "$SCROOT/report.txt"
check_contains "syscheck disk" "sda" cat "$SCROOT/report.txt"
check_contains "syscheck net" "eth0" cat "$SCROOT/report.txt"
scout=$(env TMPDIR="$SCROOT" SYSCHECK_OS=Linux SYSCHECK_PROC="$SCROOT/proc" SYSCHECK_DOCKER_CMD="$SCROOT/bin/docker" SYSCHECK_REPORT="$SCROOT/ok.txt" SYSCHECK_CPU_TOTAL_MAX=100 SYSCHECK_MEM_TOTAL_MAX=100 SYSCHECK_SWAP_MAX=100 SYSCHECK_LOAD_PER_CORE_MAX=999 SYSCHECK_ZOMBIE_MAX=999 SYSCHECK_DISK_UTIL_MAX=100 SYSCHECK_DISK_DEV_READ_MB_MAX=9999 SYSCHECK_DISK_DEV_WRITE_MB_MAX=9999 SYSCHECK_DISK_PROC_READ_MB_MAX=9999 SYSCHECK_DISK_PROC_WRITE_MB_MAX=9999 SYSCHECK_DISK_SPACE_MAX=100 SYSCHECK_NET_MB_MAX=9999 SYSCHECK_GPU_UTIL_MAX=100 SYSCHECK_GPU_MEM_MAX=100 "$U" syscheck --interval 1 --top 5 2>/dev/null)
case "$scout" in *"syscheck: OK - no issues detected"*) ok ;; *) bad "syscheck OK output ($scout)" ;; esac
case "$scout" in *"CPU 0.0%"*) ok ;; *) bad "syscheck summary missing ($scout)" ;; esac
scout=$(env TMPDIR="$SCROOT" SYSCHECK_OS=Linux SYSCHECK_PROC="$SCROOT/proc" SYSCHECK_DOCKER_CMD="$SCROOT/bin/docker" SYSCHECK_REPORT="$SCROOT/alert.txt" SYSCHECK_CPU_TOTAL_MAX=100 SYSCHECK_MEM_TOTAL_MAX=100 SYSCHECK_SWAP_MAX=100 SYSCHECK_LOAD_PER_CORE_MAX=999 SYSCHECK_ZOMBIE_MAX=999 SYSCHECK_DISK_UTIL_MAX=100 SYSCHECK_DISK_DEV_READ_MB_MAX=9999 SYSCHECK_DISK_DEV_WRITE_MB_MAX=9999 SYSCHECK_DISK_PROC_READ_MB_MAX=-1 SYSCHECK_DISK_PROC_WRITE_MB_MAX=9999 SYSCHECK_DISK_SPACE_MAX=100 SYSCHECK_NET_MB_MAX=9999 SYSCHECK_GPU_UTIL_MAX=100 SYSCHECK_GPU_MEM_MAX=100 "$U" syscheck --interval 1 --top 5 2>/dev/null)
scrc=$?
[ "$scrc" = 1 ] && ok || bad "syscheck alert exit ($scrc)"
case "$scout" in *"disk_read_high: pid 123 (web)"*) ok ;; *) bad "syscheck IO target ($scout)" ;; esac
case "$scout" in *"process/container I/O"*) ok ;; *) bad "syscheck IO hint ($scout)" ;; esac

if [ "$(uname -s 2>/dev/null)" = Darwin ]; then
  mkdir -p "$SCROOT/macbin"
  cat >"$SCROOT/macbin/top" <<'EOF'
#!/bin/sh
cat <<'OUT'
CPU usage: 10.0% user, 5.0% sys, 85.0% idle
PhysMem: 1000M used (200M wired), 7000M unused.

PID    CPU    MEM    COMMAND
100    1.0    2.0    launchd

PID    CPU    MEM    COMMAND
200    50.0   20.0   stress
201    5.0    10.0   bash
OUT
EOF
  chmod +x "$SCROOT/macbin/top"
  check_rc "syscheck mac fake" 0 env TMPDIR="$SCROOT" SYSCHECK_OS=Darwin SYSCHECK_REPORT="$SCROOT/macreport.txt" PATH="$SCROOT/macbin:$PATH" SYSCHECK_CPU_TOTAL_MAX=100 SYSCHECK_MEM_TOTAL_MAX=100 SYSCHECK_LOAD_PER_CORE_MAX=999 SYSCHECK_DISK_SPACE_MAX=100 SYSCHECK_NET_MB_MAX=9999 SYSCHECK_CPU_PROC_MAX=100 SYSCHECK_MEM_PROC_MAX=100 "$U" syscheck --interval 1 --top 5
  check_contains "syscheck mac process" "stress" cat "$SCROOT/macreport.txt"
  check_contains "syscheck mac cpu" "CPU: used=15.0%" cat "$SCROOT/macreport.txt"
  scout=$(env TMPDIR="$SCROOT" SYSCHECK_OS=Darwin SYSCHECK_REPORT="$SCROOT/macok.txt" PATH="$SCROOT/macbin:$PATH" SYSCHECK_CPU_TOTAL_MAX=100 SYSCHECK_MEM_TOTAL_MAX=100 SYSCHECK_LOAD_PER_CORE_MAX=999 SYSCHECK_DISK_SPACE_MAX=100 SYSCHECK_NET_MB_MAX=9999 SYSCHECK_CPU_PROC_MAX=100 SYSCHECK_MEM_PROC_MAX=100 "$U" syscheck --interval 1 --top 5 2>/dev/null)
  case "$scout" in *"syscheck: OK - no issues detected"*) ok ;; *) bad "syscheck mac OK ($scout)" ;; esac
  case "$scout" in *"CPU 15.0%"*) ok ;; *) bad "syscheck mac summary ($scout)" ;; esac
fi

# --- docker kill / compose kill --------------------------------------------
mkdir -p "$TMP/fakebin" "$TMP/dccase"
: >"$TMP/dccase/compose.yml"
cat >"$TMP/fakebin/docker" <<'EOF'
#!/bin/sh
case "$1" in
  ps) printf 'web\napi\n' ;;
  kill) printf 'DK %s %s\n' "$3" "$4" ;;
  inspect)
    if [ "${FAKE_RUNNING:-0}" = 1 ]; then printf 'true\n'; else printf 'false\n'; fi
    ;;
  rm) printf 'RM %s\n' "$3" ;;
  compose)
    case "$2" in
      version) exit 0 ;;
      ps)
        case "$3" in
          --services) printf 'web\napi\n' ;;
          -q) printf 'id-web\n' ;;
          *) printf 'web\napi\n' ;;
        esac
        ;;
      kill) printf 'DC %s %s\n' "$4" "$5" ;;
      rm) printf 'RM-SVC %s\n' "$5" ;;
      *) exit 0 ;;
    esac
    ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$TMP/fakebin/docker"
check_rc "dk help without docker" 0 "$U" dk help
check_rc "dc help without docker" 0 "$U" dc help
check_contains "dk help lists kill" "kill/kill9" "$U" dk help
check_contains "top help lists kill" "kill/kill9" "$U" help
check_contains "commands lists kill" "kill/kill9" "$U" commands
check_contains "dk kill TERM" "DK TERM web" env PATH="$TMP/fakebin:$PATH" "$U" dk kill web --yes
check_contains "dk kill9" "DK KILL api" env PATH="$TMP/fakebin:$PATH" "$U" dk kill9 api --yes
check_contains "dk kill -9" "DK KILL web" env PATH="$TMP/fakebin:$PATH" "$U" dk kill -9 web --yes
check_contains "dk kill9 zombie fallback" "RM api" env FAKE_RUNNING=1 PATH="$TMP/fakebin:$PATH" "$U" dk kill9 api --yes
check_rc "dk kill no tty selection" 1 env PATH="$TMP/fakebin:$PATH" "$U" dk kill
dcout=$(cd "$TMP/dccase" && PATH="$TMP/fakebin:$PATH" "$U" dc kill web --yes 2>/dev/null)
case "$dcout" in *"DC TERM web"*) ok ;; *) bad "dc kill TERM ($dcout)" ;; esac
dcout=$(cd "$TMP/dccase" && PATH="$TMP/fakebin:$PATH" "$U" dc kill9 api --yes 2>/dev/null)
case "$dcout" in *"DC KILL api"*) ok ;; *) bad "dc kill9 ($dcout)" ;; esac
dcout=$(cd "$TMP/dccase" && FAKE_RUNNING=1 PATH="$TMP/fakebin:$PATH" "$U" dc kill9 api --yes 2>/dev/null)
case "$dcout" in *"RM-SVC api"*) ok ;; *) bad "dc kill9 zombie fallback ($dcout)" ;; esac

# --- quick commands and log ------------------------------------------------
check_rc "help quick alias" 0 "$U" help quick
check_contains "help quick lists list" "quick list" "$U" help quick
check_rc "q add" 0 "$U" q add hello "echo hi \"\$1\""
check_out "q run" "hi there" "$U" q hello there
check_contains "q list" "hello" "$U" q ls
check_contains "quick list" "hello" "$U" quick list
check_contains "q list one" "hello" "$U" q l hello
check_rc "q list missing" 1 "$U" q l no-such-quick
check_contains "q path exists" "quick/hello" "$U" q p hello
check_rc "q path missing" 1 "$U" q p no-such-quick
check_rc "q path escape" 1 "$U" q p ../hello
check_rc "q cat" 0 "$U" q cat hello
check_rc "q rm" 0 "$U" q rm hello
if [ ! -f "$U_DIR/quick/hello" ]; then ok; else bad "q rm did not remove the command"; fi

# short quick forms
check_rc "q short add" 0 "$U" q a shorty 'echo short'
check_out "q short run" "short" "$U" q r shorty
check_contains "q short list" "shorty" "$U" q l
check_rc "q short delete" 0 "$U" q d shorty
if [ ! -f "$U_DIR/quick/shorty" ]; then ok; else bad "q short delete did not remove"; fi

for i in 1 2 3 4 5 6; do
  "$U" log --lines 3 "$TMP/app.log" "message $i"
done
if [ -f "$TMP/app.log" ] && grep -q "message 6" "$TMP/app.log"; then ok; else bad "log append"; fi
lines=$(wc -l <"$TMP/app.log" | tr -d ' ')
if [ "$lines" -le 3 ]; then ok; else bad "log rotation ($lines lines)"; fi

# --- archive (optional) ----------------------------------------------------
if command -v 7z >/dev/null 2>&1 || command -v 7za >/dev/null 2>&1 || command -v zip >/dev/null 2>&1; then
  mkdir -p "$TMP/z"
  printf 'zipme\n' >"$TMP/z/x.txt"
  if "$U" zip --out "$TMP/z.zip" "$TMP/z/x.txt" >/dev/null 2>&1; then
    ok
    if "$U" zip ls "$TMP/z.zip" >/dev/null 2>&1; then ok; else bad "zip ls"; fi
    if "$U" zip unzip "$TMP/z.zip" --dest "$TMP/zout" >/dev/null 2>&1 &&
      [ -f "$TMP/zout/x.txt" ]; then
      ok
    else
      bad "zip unzip"
    fi
  else
    bad "zip create"
  fi
fi

# --- platform and services -------------------------------------------------
check_rc "os" 0 "$U" os
check_rc "os pkg" 0 "$U" os pkg
check_rc "os short info" 0 "$U" os i
check_out "date short fmt" "$(date +%Y)" "$U" date f "%Y"
check_rc "date short epoch" 0 "$U" date e 0
check_rc "ip short local" 0 "$U" ip l
check_rc "self-update short list" 0 "$U" self-update l
check_rc "find short name" 0 "$U" find -n u "$ROOT"
check_rc "pkg short manager" 0 "$U" pkg m
case "$(uname -s 2>/dev/null)" in
  Darwin) check_rc "os is mac" 0 "$U" os is mac ;;
  *) check_rc "os is linux" 0 "$U" os is linux ;;
esac
check_rc "doctor" 0 "$U" doctor
if command -v python3 >/dev/null 2>&1; then
  if "$U" --json doctor | python3 -c 'import json,sys; d=json.load(sys.stdin); assert "deps" in d and "load" in d' 2>/dev/null; then
    ok
  else
    bad "doctor --json is not valid JSON"
  fi
  if "$U" --json commands | python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d) > 30' 2>/dev/null; then
    ok
  else
    bad "commands --json is not valid JSON"
  fi
fi
check_rc "dc without compose" 3 "$U" dc up
check_rc "clone usage" 2 "$U" clone
check_rc "g log" 0 "$U" g log 3
check_rc "g st" 0 "$U" g st
check_rc "g short log" 0 "$U" g l 3
check_rc "g short status" 0 "$U" g s

if command -v screen >/dev/null 2>&1; then
  check_rc "screen ls" 0 "$U" screen ls
fi

# --- aliases ---------------------------------------------------------------
check_rc "alias string" 0 "$U" string eq a a
check_out "alias b64d" "hello" "$U" b64d aGVsbG8=
check_rc "alias sf help" 0 "$U" sf --help
check_rc "alias process help" 0 "$U" process --help
check_rc "alias download-git help" 0 "$U" download-git --help
check_rc "nested pkg help" 0 "$U" pkg install --help
check_rc "nested g help" 0 "$U" g reset --help
check_rc "nested q help" 0 "$U" q add --help

# --- function-based script dispatch ---------------------------------------
cat >"$TMP/strict.sh" <<'EOF'
#!/usr/bin/env bash
hello() { echo "hello $1"; }
eval "$("$U_UNDER_TEST" _strict)"
EOF
check_out "strict dispatch" "hello world" env U_UNDER_TEST="$U" bash "$TMP/strict.sh" hello world
check_contains "strict help" "hello" env U_UNDER_TEST="$U" bash "$TMP/strict.sh"
check_rc "strict missing function" 2 env U_UNDER_TEST="$U" bash "$TMP/strict.sh" nope

# unquoted compatibility form: eval $(u _strict $@)
cat >"$TMP/strict-unquoted.sh" <<'EOF'
#!/usr/bin/env bash
hello() { echo "hello $1"; }
eval $("$U_UNDER_TEST" _strict $@)
EOF
check_out "strict unquoted dispatch" "hello world" env U_UNDER_TEST="$U" bash "$TMP/strict-unquoted.sh" hello world
check_rc "strict unquoted missing" 2 env U_UNDER_TEST="$U" bash "$TMP/strict-unquoted.sh" nope

# old _PATH / _PATHFULL compatibility
cat >"$TMP/path-compat.sh" <<'EOF'
#!/usr/bin/env bash
DIR="$(eval "$("$U_UNDER_TEST" _PATH)")"
FILE="$(eval "$("$U_UNDER_TEST" _PATHFULL)")"
printf '%s\n%s\n' "$DIR" "$FILE"
EOF
check_contains "PATH compat dir" "$(cd -P "$TMP" && pwd)" env U_UNDER_TEST="$U" bash "$TMP/path-compat.sh"
check_contains "PATHFULL compat file" "path-compat.sh" env U_UNDER_TEST="$U" bash "$TMP/path-compat.sh"

# extra dispatcher and mirror list
check_rc "ex help" 0 "$U" ex
check_rc "ex bad key" 2 "$U" ex z
check_contains "ex mirrors" "jsdelivr" "$U" ex m
check_rc "self-update list" 0 "$U" self-update --list
check_contains "self-update mirrors" "jsdelivr" "$U" self-update --list
check_rc "ex update list" 0 "$U" ex u --list

# --- setup and self-update (local only) ------------------------------------
mkdir -p "$TMP/home"
if HOME="$TMP/home" U_DIR="$TMP/setup" "$U" setup --no-rc >/dev/null 2>&1 &&
  [ -x "$TMP/setup/bin/u" ]; then
  ok
else
  bad "setup --no-rc"
fi
mkdir -p "$TMP/home2"
HOME="$TMP/home2" U_DIR="$TMP/setup2" "$U" setup >/dev/null 2>&1
rc_file=$(ls "$TMP/home2"/.zshrc "$TMP/home2"/.bashrc "$TMP/home2"/.bash_profile 2>/dev/null | head -n 1)
if [ -n "$rc_file" ] && grep -qF '# >>> u >>>' "$rc_file"; then
  ok
else
  bad "setup rc block"
fi
if grep -qF '# >>> u env >>>' "$TMP/home2/.bash_env" &&
  grep -qF '# >>> u shell >>>' "$TMP/home2/.bash_mine" &&
  grep -qF 'cdd' "$TMP/home2/.bash_mine"; then
  ok
else
  bad "setup shell blocks"
fi
check_out "installed copy version" "2.7.4" "$TMP/setup/bin/u" version

ver=$("$U" version)
sed "s/^U_VERSION=\"$ver\"/U_VERSION=\"9.9.9\"/" "$U" >"$TMP/fake-u"
chmod +x "$TMP/fake-u"
if U_DIR="$TMP/update" U_UPDATE_URL="file://$TMP/fake-u" "$U" self-update >/dev/null 2>&1; then
  ok
else
  bad "self-update"
fi
check_out "self-update installed version" "9.9.9" "$TMP/update/bin/u" version

# --- clone reads ~/.bash_env ----------------------------------------------
mkdir -p "$TMP/fakebin" "$TMP/clones"
cat >"$TMP/fakebin/git" <<'EOF'
#!/bin/sh
printf 'GIT %s\n' "$*"
EOF
chmod +x "$TMP/fakebin/git"
cat >"$TMP/clone.env" <<EOF
U_GIT_USER=testuser
_U2_GIT_CLONE_TO_DIR=$TMP/clones
EOF
clone_out=$(U_ENV_FILE="$TMP/clone.env" PATH="$TMP/fakebin:$PATH" "$U" clone --dir "$TMP/clones" bare 2>/dev/null)
case "$clone_out" in
  *"GIT clone https://github.com/testuser/bare.git"*) ok ;;
  *) bad "clone did not read U_GIT_USER from bash_env ($clone_out)" ;;
esac
clone_out=$(U_ENV_FILE="$TMP/clone.env" PATH="$TMP/fakebin:$PATH" "$U" clone other 2>/dev/null)
case "$clone_out" in
  *"$TMP/clones/other"*) ok ;;
  *) bad "clone did not read the clone dir from bash_env ($clone_out)" ;;
esac

# --- bash 3.2 compatibility ------------------------------------------------
if [ -x /bin/bash ]; then
  check_rc "bash /bin/bash version" 0 /bin/bash "$U" version
  check_rc "bash /bin/bash self test" 0 /bin/bash "$U" _selftest
  check_rc "bash /bin/bash find" 0 /bin/bash "$U" find "U_VERSION" "$U"
  check_rc "bash /bin/bash date" 0 /bin/bash "$U" date epoch 0
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
