#!/usr/bin/env bash
#
# Tests for send_news_over_email.sh. A stand-in `mutt` goes first in PATH and records what
# it was asked to send, so no email is sent and no mail account is needed. Needs the same
# Linux tools as the script. Run it from anywhere: bash tests/test.sh

set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/send_news_over_email.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# The stand-in mutt: records "subject|attachment|recipient|body", one line per email,
# and fails for an attachment whose name contains FAIL.
mkdir -p "$WORK/bin"
cat >"$WORK/bin/mutt" <<'EOF'
#!/usr/bin/env bash
subject="" attachment="" recipient=""
while (( $# > 0 )); do
  case $1 in
    -s) subject=$2; shift 2 ;;
    -a) attachment=$2; shift 2 ;;
    --) recipient=$2; shift 2 ;;
    *) echo "stand-in mutt: unexpected argument $1" >&2; exit 64 ;;
  esac
done
body=$(cat)
echo "$subject|${attachment##*/}|$recipient|$body" >>"$MUTT_CALLS"
[[ ${attachment##*/} != *FAIL* ]]
EOF
chmod +x "$WORK/bin/mutt"
REAL_PATH=$PATH
export PATH="$WORK/bin:$PATH"
export MUTT_CALLS="$WORK/calls"

today=$(date '+%Y-%m-%d')
passed=0
failed=0
out=""
rc=0

# setup SOURCE...: an empty news folder, a sources file with these lines, a body file.
setup() {
  rm -rf "$WORK/news"
  mkdir -p "$WORK/news"
  : >"$MUTT_CALLS"
  printf '%s\n' "$@" >"$WORK/sources"
  echo "Enjoy." >"$WORK/body"
}

# news NAME [AGE]: a news file in the news folder, last changed AGE ago (an hour by default).
news() {
  mkdir -p "$(dirname "$WORK/news/$1")"
  echo "news" >"$WORK/news/$1"
  touch -d "${2:-1 hour ago}" "$WORK/news/$1"
}

# run [OPTION...]: runs the script with the test's files and these options, which win over
# the defaults. Sets out (stdout and stderr) and rc.
run() {
  out=$("$SCRIPT" --recipient reader@example.com --sources-file "$WORK/sources" \
    --body-file "$WORK/body" --from-dir "$WORK/news" "$@" 2>&1)
  rc=$?
}

# expect NAME RC [REGEX...]: the last run exited with RC, and its output matches each REGEX.
expect() {
  local name=$1 want=$2 regex ok=1
  shift 2
  if (( rc != want )); then ok=0; fi
  for regex in "$@"; do
    if ! grep -q -E -e "$regex" <<<"$out"; then ok=0; fi
  done
  if (( ok )); then
    passed=$((passed + 1))
    echo "ok    $name"
  else
    failed=$((failed + 1))
    echo "FAIL  $name: exit $rc (expected $want), output:"
    while IFS= read -r line; do echo "      $line"; done <<<"$out"
  fi
}

# sent NAME [LINE...]: the stand-in mutt was asked for exactly these emails, in this order.
sent() {
  local name=$1 want have
  shift
  want=$(if (( $# > 0 )); then printf '%s\n' "$@"; fi)
  have=$(cat "$MUTT_CALLS")
  if [[ $have == "$want" ]]; then
    passed=$((passed + 1))
    echo "ok    $name"
  else
    failed=$((failed + 1))
    echo "FAIL  $name"
    echo "      expected: ${want//$'\n'/ / }"
    echo "      got:      ${have//$'\n'/ / }"
  fi
}

echo "# Usage"

out=$("$SCRIPT" --help 2>&1); rc=$?
expect "--help prints the usage and exits 0" 0 '^Usage: ' '--max-size-mb MB'

out=$("$SCRIPT" 2>&1); rc=$?
expect "no arguments: usage, exit 2" 2 '^Usage: '

setup Alpha
news Alpha-1.epub

run --no-such-option
expect "an unknown option: exit 2" 2 "unrecognized option"

out=$("$SCRIPT" --recipient reader@example.com 2>&1); rc=$?
expect "missing options are named: exit 2" 2 'missing --sources-file --body-file --from-dir'

run --recipient not-an-address
expect "a recipient that isn't an address: exit 2" 2 "doesn't look like an email address"
sent "  and nothing is sent"

run --recipient reader@example.invalid
expect "a recipient with a long top-level domain is accepted" 0

for days in 0 -1 2x ""; do
  run --max-num-days "$days"
  expect "--max-num-days '$days': exit 2" 2 'max-num-days must be'
done
for mb in -1 1.5 x; do
  run --max-size-mb "$mb"
  expect "--max-size-mb '$mb': exit 2" 2 'max-size-mb must be'
done

run --sources-file "$WORK/missing"
expect "a missing sources file: exit 2" 2 'no sources file at'
run --body-file "$WORK/missing"
expect "a missing body file: exit 2" 2 'no body file at'
run --from-dir "$WORK/missing"
expect "a missing news folder: exit 2" 2 'no folder at'

setup "" "# only a comment" "   "
run
expect "a sources file without sources: exit 2" 2 'lists no sources'

if PATH=$REAL_PATH command -v mutt >/dev/null 2>&1; then
  echo "skip  Mutt missing: a real mutt is installed here, and the tests must never reach it"
else
  setup Alpha
  news Alpha-1.epub
  out=$(PATH=$REAL_PATH "$SCRIPT" --recipient reader@example.com --sources-file "$WORK/sources" \
    --body-file "$WORK/body" --from-dir "$WORK/news" 2>&1)
  rc=$?
  expect "Mutt missing: exit 2" 2 'needs Mutt'
fi

echo "# Sending"

setup Alpha "Beta Weekly" Gamma
news "Alpha-2024-01-05-1500.epub"
news "Beta Weekly-2024-01-05-1500.epub"
news "Gamma-2024-01-01-1500.epub" "5 days ago"
news "Unrelated-2024-01-05-1500.epub"
run
expect "one email per source that has a recent file; exit 0" 0 \
  'Gamma: no file from the last 3 day' 'done: 2 sent, 1 without a file \(Gamma\)\.'
sent "  subject, attachment, recipient and body" \
  "$today Alpha|Alpha-2024-01-05-1500.epub|reader@example.com|Enjoy." \
  "$today Beta Weekly|Beta Weekly-2024-01-05-1500.epub|reader@example.com|Enjoy."

: >"$MUTT_CALLS"
run --max-num-days 7
expect "--max-num-days 7 includes a file from 5 days ago" 0 'done: 3 sent\.'
: >"$MUTT_CALLS"
run -m 7
expect "-m 7 does the same" 0 'done: 3 sent\.'
sent "  and sends it" \
  "$today Alpha|Alpha-2024-01-05-1500.epub|reader@example.com|Enjoy." \
  "$today Beta Weekly|Beta Weekly-2024-01-05-1500.epub|reader@example.com|Enjoy." \
  "$today Gamma|Gamma-2024-01-01-1500.epub|reader@example.com|Enjoy."

setup Alpha
news "Alpha-older.epub" "50 hours ago"
news "Alpha-newest.epub" "1 hour ago"
news "Alpha-old.epub" "2 days ago"
run
expect "several files for one source: says so" 0 'Alpha: 3 files match, sending the newest'
sent "  and sends only the newest" "$today Alpha|Alpha-newest.epub|reader@example.com|Enjoy."

setup
printf '\n# Alpha\n  Beta  \r\n\n' >"$WORK/sources"
news Alpha-1.epub
news Beta-1.epub
run
expect "comments, blank lines, spaces and CRs in the sources file" 0 'done: 1 sent\.'
sent "  only the listed source is sent, and a blank line matches nothing" \
  "$today Beta|Beta-1.epub|reader@example.com|Enjoy."

setup "A*"
news "Alpha.epub" "1 hour ago"
news "Weekly A* digest.epub" "2 hours ago"
run
sent "a source's name is matched literally, not as a pattern" \
  "$today A*|Weekly A* digest.epub|reader@example.com|Enjoy."

setup Alpha
news "2024/01/Alpha-1.epub"
run
sent "files in subfolders are found" "$today Alpha|Alpha-1.epub|reader@example.com|Enjoy."

setup Alpha
run
expect "no file at all is not an error" 0 'done: 0 sent, 1 without a file \(Alpha\)\.'

echo "# Failures"

setup Alpha Beta Gamma
news Alpha-1.epub
news Beta-FAIL.epub
news Gamma-1.epub
run
expect "a failed send is reported, the run goes on, exit 1" 1 \
  'Beta: FAILED, mutt exited with status 1' 'done: 2 sent, 1 failed \(Beta\)\.'
sent "  every source is tried" \
  "$today Alpha|Alpha-1.epub|reader@example.com|Enjoy." \
  "$today Beta|Beta-FAIL.epub|reader@example.com|Enjoy." \
  "$today Gamma|Gamma-1.epub|reader@example.com|Enjoy."

setup Alpha Beta
news Alpha-1.epub
news Beta-1.epub
truncate -s 2000001 "$WORK/news/Beta-1.epub"
run --max-size-mb 2
expect "a file over --max-size-mb is skipped, exit 1" 1 \
  'Beta: SKIPPED Beta-1.epub \(2.0 MB, over --max-size-mb 2\)' 'done: 1 sent, 1 too large \(Beta\)\.'
sent "  and the others are sent" "$today Alpha|Alpha-1.epub|reader@example.com|Enjoy."

: >"$MUTT_CALLS"
truncate -s 2000000 "$WORK/news/Beta-1.epub"
run --max-size-mb 2
expect "a file of exactly --max-size-mb is sent" 0 'done: 2 sent\.'

: >"$MUTT_CALLS"
truncate -s 30000000 "$WORK/news/Beta-1.epub"
run
expect "without --max-size-mb there is no limit" 0 'Beta: sending Beta-1.epub \(30.0 MB\)' 'done: 2 sent\.'

setup Alpha
news Alpha-1.epub
for size_and_shown in 400000:0.4 1949999:1.9 1950000:2.0 26049999:26.0; do
  bytes=${size_and_shown%%:*}
  shown=${size_and_shown##*:}
  truncate -s "$bytes" "$WORK/news/Alpha-1.epub"
  run
  expect "a file of $bytes bytes is shown as $shown MB" 0 \
    "Alpha: sending Alpha-1.epub \(${shown/./\\.} MB\)"
done

echo
echo "$passed passed, $failed failed"
(( failed == 0 ))
