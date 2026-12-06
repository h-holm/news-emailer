#!/usr/bin/env bash
#
# send_news_over_email.sh: emails the newest news file of each source in a sources file to
# one recipient with Mutt, one email per file. Meant to run from cron once the news has
# been fetched. Run it with --help for the options.
#
# Needs Linux: bash 5.1 or later, getopt from util-linux, GNU find and coreutils, and a
# Mutt that is set up to send mail.

# No `set -e`: one failed send must not stop the others. Failures are counted instead.
set -uo pipefail

PROGRAM_NAME=$(basename "$0")
DEFAULT_MAX_NUM_DAYS=3
MAX_NUM_DAYS=$DEFAULT_MAX_NUM_DAYS
MAX_SIZE_MB=0

usage() {
  cat <<EOF
Usage: $PROGRAM_NAME -r ADDRESS -s FILE -b FILE -f DIR [-m DAYS] [--max-size-mb MB]

Emails each news source's newest file in DIR to ADDRESS, one email per file, with Mutt.
A file belongs to a source when its name contains the source's name. Only files changed
in the last DAYS days count.

  -r, --recipient ADDRESS    Email address to send to.
  -s, --sources-file FILE    News sources, one per line. Blank lines and lines that start
                             with # are ignored.
  -b, --body-file FILE       Text file with the body of every email.
  -f, --from-dir DIR         Folder with the news files (subfolders are searched too).
  -m, --max-num-days DAYS    Only send files changed in the last DAYS days. Default: $DEFAULT_MAX_NUM_DAYS.
      --max-size-mb MB       Skip files larger than MB megabytes (1 MB = 1,000,000 bytes)
                             instead of sending them. Default: 0, no limit.
  -h, --help                 Show this help and exit.

Exit status: 0 when every file found was sent, 1 when a send failed or a file was
skipped as too large, 2 on wrong usage or a missing requirement.
EOF
}

# die MESSAGE: print MESSAGE to stderr and exit with status 2.
die() {
  echo "$PROGRAM_NAME: $1" >&2
  exit 2
}

# The requirements the rest of the script relies on: bash 5.1 or later, the getopt from
# util-linux, GNU find (-printf) and coreutils (stat -c). macOS has bash 3.2 and BSD tools.
if (( BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 1) )); then
  die "needs bash 5.1 or later, this is bash $BASH_VERSION."
fi
getopt --test >/dev/null 2>&1
if (( $? != 4 )); then
  die "needs the getopt from util-linux (enhanced getopt), which this system lacks."
fi
# shellcheck disable=SC2185 # find --version takes no path
if [[ $(find --version 2>/dev/null) != *"GNU findutils"* ||
      $(stat --version 2>/dev/null) != *coreutils* ]]; then
  die "needs GNU find and coreutils, which this system lacks."
fi

if (( $# == 0 )); then
  usage >&2
  exit 2
fi

if ! OPTS=$(getopt --name "$PROGRAM_NAME" \
    --options r:s:b:f:m:h \
    --longoptions recipient:,sources-file:,body-file:,from-dir:,max-num-days:,max-size-mb:,help \
    -- "$@"); then
  echo "Run '$PROGRAM_NAME --help' for the options." >&2
  exit 2
fi
eval set -- "$OPTS"

RECIPIENT=""
SOURCES_FILE=""
BODY_FILE=""
FROM_DIR=""
while true; do
  case $1 in
    -r | --recipient) RECIPIENT=$2; shift 2 ;;
    -s | --sources-file) SOURCES_FILE=$2; shift 2 ;;
    -b | --body-file) BODY_FILE=$2; shift 2 ;;
    -f | --from-dir) FROM_DIR=$2; shift 2 ;;
    -m | --max-num-days) MAX_NUM_DAYS=$2; shift 2 ;;
    --max-size-mb) MAX_SIZE_MB=$2; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    --) shift; break ;;
    *) die "unexpected option: $1" ;;
  esac
done
if (( $# > 0 )); then
  die "unexpected argument: $1 (run '$PROGRAM_NAME --help' for the options)"
fi

missing=()
[[ -n $RECIPIENT ]] || missing+=(--recipient)
[[ -n $SOURCES_FILE ]] || missing+=(--sources-file)
[[ -n $BODY_FILE ]] || missing+=(--body-file)
[[ -n $FROM_DIR ]] || missing+=(--from-dir)
if (( ${#missing[@]} > 0 )); then
  die "missing ${missing[*]} (run '$PROGRAM_NAME --help' for the options)"
fi

# A plain sanity check, not a full RFC 5322 parser: something@domain.tld, no spaces.
if [[ ! $RECIPIENT =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
  die "'$RECIPIENT' doesn't look like an email address (--recipient)."
fi
[[ -f $SOURCES_FILE ]] || die "no sources file at '$SOURCES_FILE' (--sources-file)."
[[ -f $BODY_FILE ]] || die "no body file at '$BODY_FILE' (--body-file)."
[[ -d $FROM_DIR ]] || die "no folder at '$FROM_DIR' (--from-dir)."
if [[ ! $MAX_NUM_DAYS =~ ^[1-9][0-9]*$ ]]; then
  die "--max-num-days must be a whole number of days, 1 or more, not '$MAX_NUM_DAYS'."
fi
if [[ ! $MAX_SIZE_MB =~ ^[0-9]+$ ]]; then
  die "--max-size-mb must be a whole number of megabytes, 0 for no limit, not '$MAX_SIZE_MB'."
fi
if ! command -v mutt >/dev/null 2>&1; then
  die "needs Mutt (http://www.mutt.org), installed and set up to send mail."
fi

# The sources, without blank lines, comment lines, surrounding spaces or a Windows CR.
sources=()
while IFS= read -r line || [[ -n $line ]]; do
  line=${line%$'\r'}
  line=${line#"${line%%[![:space:]]*}"}
  line=${line%"${line##*[![:space:]]}"}
  if [[ -z $line || $line == '#'* ]]; then continue; fi
  sources+=("$line")
done <"$SOURCES_FILE"
if (( ${#sources[@]} == 0 )); then
  die "'$SOURCES_FILE' lists no sources (--sources-file)."
fi

# The files changed in the last MAX_NUM_DAYS days, newest first.
recent=()
while IFS= read -r -d '' entry; do
  recent+=("${entry#*$'\t'}")
done < <(find "$FROM_DIR" -type f -mtime "-$MAX_NUM_DAYS" -printf '%T@\t%p\0' | LC_ALL=C sort -z -n -r)

echo "-------------------------------------------------------------"
echo "$(date '+%Y-%m-%d %H:%M:%S') $PROGRAM_NAME: ${#sources[@]} source(s)," \
  "files from the last $MAX_NUM_DAYS day(s) in $FROM_DIR"

today=$(date '+%Y-%m-%d')
sent=0
failed=()
too_large=()
not_found=()
for source in "${sources[@]}"; do
  # The newest recent file whose name contains the source's name, taken literally.
  file=""
  matches=0
  for path in "${recent[@]}"; do
    if [[ ${path##*/} == *"$source"* ]]; then
      matches=$((matches + 1))
      if [[ -z $file ]]; then file=$path; fi
    fi
  done

  if [[ -z $file ]]; then
    echo "$source: no file from the last $MAX_NUM_DAYS day(s)"
    not_found+=("$source")
    continue
  fi

  size=$(stat -c %s -- "$file")
  tenths=$(( (size + 50000) / 100000 ))
  size_mb="$(( tenths / 10 )).$(( tenths % 10 )) MB"
  if (( matches > 1 )); then
    echo "$source: $matches files match, sending the newest"
  fi
  if (( MAX_SIZE_MB > 0 && size > MAX_SIZE_MB * 1000000 )); then
    echo "$source: SKIPPED ${file##*/} ($size_mb, over --max-size-mb $MAX_SIZE_MB)" >&2
    too_large+=("$source")
    continue
  fi

  echo "$source: sending ${file##*/} ($size_mb)"
  if mutt -s "$today $source" -a "$file" -- "$RECIPIENT" <"$BODY_FILE"; then
    sent=$((sent + 1))
  else
    echo "$source: FAILED, mutt exited with status $?" >&2
    failed+=("$source")
  fi
done

summary="$sent sent"
if (( ${#failed[@]} > 0 )); then summary+=", ${#failed[@]} failed (${failed[*]})"; fi
if (( ${#too_large[@]} > 0 )); then summary+=", ${#too_large[@]} too large (${too_large[*]})"; fi
if (( ${#not_found[@]} > 0 )); then summary+=", ${#not_found[@]} without a file (${not_found[*]})"; fi
echo "$(date '+%Y-%m-%d %H:%M:%S') $PROGRAM_NAME: done: $summary."

if (( ${#failed[@]} > 0 || ${#too_large[@]} > 0 )); then
  exit 1
fi
exit 0
