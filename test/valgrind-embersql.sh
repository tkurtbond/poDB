#!/bin/sh
# Run a program that uses DbEmbersql under valgrind:
#
#   valgrind-embersql.sh <log file> <program> [<argument> ...]
#
# Firebird and ICU, which it loads, keep memory until the program exits and
# read some that was never set.  They are unloaded before valgrind reports,
# so a suppression file cannot name them all.  Instead this fails if the
# program does, or if a report has DbEmbersql among its callers and none of
# their libraries: a statement or a connection that the driver forgot to
# free, or a wrong read or write of its own.  newlocale is EmberSQL's locale,
# which it makes once.

log=$1; shift
valgrind -q --leak-check=full --show-leak-kinds=all --log-file="$log" \
  --suppressions="$(dirname "$0")/valgrind.supp" "$@" || exit 1
sed 's/^==[0-9]*== *//' "$log" | awk '
  BEGIN { RS = "" }
  /DbEmbersql\.|podb_ember/ && !/libEngine|libfbclient|libicu|newlocale/ { print $0 "\n"; bad = 1 }
  END { exit bad }' >&2
