#!/bin/bash
# Copyright (C) 2026 Toitware ApS.
# Use of this source code is governed by a Zero-Clause BSD license that can
# be found in the tests/TESTS_LICENSE file.

# Tests the commands that write files and quit.  Only works on files in a
# temporary directory.

TOIT_RUN=$1
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
exitvalue=0

# Usage: check <name> <input> <commands> <expected file> <expected output>
# The strings are printf formats.  Edits $DIR/file, and also leaves the output
# in $DIR/out.
check() {
  printf "$2" > "$DIR/file"
  printf "$3" | $TOIT_RUN bin/ted.toit "$DIR/file" > "$DIR/out" 2>&1
  status=$?
  printf "$4" > "$DIR/expected-file"
  printf "$5" > "$DIR/expected-out"
  if [ $status = 0 ] &&
      cmp "$DIR/expected-file" "$DIR/file" &&
      diff -u "$DIR/expected-out" "$DIR/out"; then
    echo "ok: $1"
  else
    echo "FAILED: $1 (exit code $status)"
    exitvalue=1
  fi
}

# Every session has commands after the quit, to see that they are not run.
check "write"            'a\nb\n'     '1s/a/xyz/\nw\nq\n1p\n'   'xyz\nb\n'   '4\n6\n'
check "write and quit"   'a\nb\n'     '1d\nwq\n1p\n'            'b\n'        '4\n2\n'
check "quit"             'a\nb\n'     'q\n1p\n'                 'a\nb\n'     '4\n'
check "refuse to quit"   'a\nb\n'     '1d\nq\n1p\nq\nq\n1p\n'   'a\nb\n' \
    '4\n? Warning: buffer modified\nb\n? Warning: buffer modified\n'
check "quit anyway"      'a\nb\n'     '1d\nQ\n1p\n'             'a\nb\n'     '4\n'
check "unchanged by g"   'a\nb\n'     'g/x/d\ng/a/s/x/y/\nq\n1p\n' 'a\nb\n' '4\n'
check "changed by g"     'a\nb\n'     'g/a/d\nq\nw\nq\n'     'b\n'        \
    '4\n? Warning: buffer modified\n2\n'
check "no text"          'a\nb\n'     '1i\n.\n2a\n.\nq\n1p\n'   'a\nb\n'     '4\n'
check "insert"           ''           'i\n.\na\n.\ni\nb\n.\ni\na\n.\nw\nq\n' 'a\nb\n' '0\n4\n'
check "undo"             'a\nb\n'     '1d\nu\nq\n1p\n'         'a\nb\n'     '4\n'
check "undo after write" 'a\nb\n'     '1d\nw\nu\nq\nU\nq\n1p\n' 'b\n'       \
    '4\n2\n? Warning: buffer modified\n'
check "move nowhere"     'a\nb\n'     '1m1\n1m0\nq\n1p\n'   'a\nb\n'     '4\n'
check "read"             'a\nb'       '1r\n.n\nq\nwq\n'      'a\na\nb\nb\n' \
    '4\n4\n3\tb\n? Warning: buffer modified\n8\n'
check "empty document"   'a\nb\n'     '1,2d\nw\nq\n1p\n'        ''           '4\n0\n'
check "carriage return"  'a\r\nb\r\n' '2s/b/c/\nwq\n'           'a\r\nc\r\n' '6\n6\n'
check "missing newline"  'a\nb'       'wq\n'                    'a\nb\n'     '4\n4\n'
check "utf-8"            'é\n€\n'     '1s/é/ø/\nwq\n'           'ø\n€\n'     '7\n7\n'
check "bad write"        'a\nb\n'     '1d\n9w\nwx\nw !cat\nQ\n' 'a\nb\n' \
    "4\n? Invalid address\n? Unknown command: 'wx'\n? Writing to a command is not supported\n"

# Writing a part of the document doesn't make it saved.
check "partial write" 'a\nb\nc\n' "1s/a/x/\n1,2w $DIR/other\nq\nq\n" 'a\nb\nc\n' \
    '6\n4\n? Warning: buffer modified\n'
printf 'x\nb\n' | cmp - "$DIR/other" || exitvalue=1

# A failed write doesn't quit, and doesn't lose the changes.
printf 'a\nb\n' > "$DIR/file"
printf "1d\nwq $DIR/missing/file\n1p\nw\nq\n" | $TOIT_RUN bin/ted.toit "$DIR/file" > "$DIR/out" 2>&1
grep -q "^? Cannot write" "$DIR/out" || { echo "FAILED: no write error"; exitvalue=1; }
printf 'b\n' | cmp - "$DIR/file" || { echo "FAILED: write after error"; exitvalue=1; }

# Usage: check-new <name> <commands> <expected output>
# Edits $DIR/new, which doesn't exist.  Ignores stderr.
check-new() {
  rm -f "$DIR/new"
  printf "$2" | $TOIT_RUN bin/ted.toit "$DIR/new" > "$DIR/out" 2> "$DIR/err"
  status=$?
  printf "$3" > "$DIR/expected-out"
  if [ $status = 0 ] &&
      grep -q "new: No such file" "$DIR/err" &&
      diff -u "$DIR/expected-out" "$DIR/out"; then
    echo "ok: $1"
  else
    echo "FAILED: $1 (exit code $status)"
    cat "$DIR/err"
    exitvalue=1
  fi
}

check-new "new file" 'a\nx\ny\n.\n1p\nw\n0a\nz\n.\nwq\n' 'x\n4\n6\n'
printf 'z\nx\ny\n' | cmp - "$DIR/new" || exitvalue=1

check-new "new empty file" ',p\n1d\nwq\n' '? Invalid address\n? Invalid address\n0\n'
[ -f "$DIR/new" ] && [ ! -s "$DIR/new" ] || { echo "FAILED: no empty file"; exitvalue=1; }

printf '' > "$DIR/empty"
printf 'x\n' > "$DIR/other"
check-new "read into new file" "r $DIR/empty\nq\n" '0\n'
check-new "read and write" "r $DIR/empty\nr $DIR/other\nr $DIR/empty\n.n\nwq\n" '0\n2\n0\n1\tx\n2\n'

check-new "new file without write" 'q\n1p\n' ''
[ ! -e "$DIR/new" ] || { echo "FAILED: created without w"; exitvalue=1; }

# Something that exists, but can't be read, is not a new file.
printf 'a\nx\n.\nw\n' | $TOIT_RUN bin/ted.toit "$DIR" > "$DIR/out" 2> "$DIR/err"
status=$?
if [ $status != 1 ] || [ -s "$DIR/out" ] || ! grep -q "^Cannot read" "$DIR/err"; then
  echo "FAILED: reading a directory (exit code $status)"
  exitvalue=1
fi

exit $exitvalue
