#!/usr/bin/env bash
# Every SQL test against the migrations up to LAST (default: all). One line per file: passed / rows.
#   bash supabase/tests/local/run_tests.sh [LAST]
source "$(dirname "$0")/db.sh"
db_start
db_migrate 001 "${1:-999}"
for t in "$SUPABASE"/tests/*_test.sql; do
  name="$(basename "$t" .sql)"
  [[ "${name:0:3}" > "${1:-999}" ]] && continue
  if out="$(q -A -t -F '|' < "$t" 2>&1)"; then
    rows="$(grep -cE '\|(نجح|فشل)\|' <<<"$out")"
    ok="$(grep -cE '\|نجح\|' <<<"$out")"
    echo "$name $ok/$rows"
    grep -E '\|فشل\|' <<<"$out" | cut -c1-200 | sed 's/^/    /'
  else
    echo "$name ERROR $(grep -m1 ERROR <<<"$out" | cut -c1-200)"
  fi
done
