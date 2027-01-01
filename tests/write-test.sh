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

# Editing another file.
printf 'x\ny\n' > "$DIR/other"
OTHER="$DIR/other"
check "edit another" 'a\nb\n' "f\n1y\ne $OTHER\nx\nf\nw\nq\n1p\n" 'a\nb\n' \
    "4\n$DIR/file\n4\n$OTHER\n6\n"
printf 'x\ny\na\n' | cmp - "$OTHER" || { echo "FAILED: edit another"; exitvalue=1; }

# After undoing an 'e', 'w' must write to the original file.
printf 'x\n' > "$OTHER"
check "undo edit" 'a\nb\n' "e $OTHER\nu\n1d\nw\nq\n1p\n" 'b\n' "4\n2\n$DIR/file\n2\n"
check "redo edit" 'a\nb\n' "1d\nE $OTHER\nu\nU\n1s/x/z/\nw\nq\n1p\n" 'a\nb\n' \
    "4\n2\n$DIR/file\n$OTHER\n2\n"
printf 'z\n' | cmp - "$OTHER" || { echo "FAILED: redo edit"; exitvalue=1; }

# Undoing an 'E' gives the unsaved changes back, and they are still unsaved.
check "edit with changes" 'a\nb\n' "1d\ne $OTHER\n1p\ne $OTHER\ne $OTHER\nu\nq\nu\nq\n" 'a\nb\n' \
    "4\n? Warning: buffer modified\nb\n? Warning: buffer modified\n2\n$DIR/file\n? Warning: buffer modified\n"
check "revert" 'a\nb\n' '1d\nE\n,p\nq\n1p\n' 'a\nb\n' '4\n4\na\nb\n'

# An unreadable file leaves everything as it was.
printf '1d\nE %s\nf\n,p\nQ\n' "$DIR" | $TOIT_RUN bin/ted.toit "$DIR/new" 2>&1 |
  grep -q "^? Cannot read" || { echo "FAILED: editing a directory"; exitvalue=1; }

rm -f "$DIR/missing"
check "edit new file" 'a\nb\n' "e $DIR/missing\nq\n1p\n" 'a\nb\n' \
    "4\n? $DIR/missing: No such file\n"
[ ! -e "$DIR/missing" ] || { echo "FAILED: created without w"; exitvalue=1; }
check "write new file" 'a\nb\n' "e $DIR/missing\na\nq\n.\nw\nq\n1p\n" 'a\nb\n' \
    "4\n? $DIR/missing: No such file\n2\n"
printf 'q\n' | cmp - "$DIR/missing" || { echo "FAILED: write new file"; exitvalue=1; }

# Changing the file name leaves the original alone.
check "rename" 'a\nb\n' "1d\nf $DIR/renamed\nu\nU\nw\nq\n1p\n" 'a\nb\n' "4\n$DIR/renamed\n2\n"
printf 'b\n' | cmp - "$DIR/renamed" || { echo "FAILED: rename"; exitvalue=1; }

# Appending to a file, which may not exist.
rm -f "$DIR/log"
check "append" 'a\nb\n' "W $DIR/log\n1W $DIR/log\ng/b/.W $DIR/log\n1W\nq\n" 'a\nb\na\n' \
    '4\n4\n2\n2\n2\n'
printf 'a\nb\na\nb\n' | cmp - "$DIR/log" || { echo "FAILED: append"; exitvalue=1; }

# The command list of a 'g' doesn't make an unchanged document count as changed.
check "edit in list" 'a\nb\n' "g/./e $OTHER\\\\\np\nq\n1p\n" 'a\nb\n' '4\n2\nz\n'
check "write in list" 'a\nb\n' 'g/a/w\\\nd\nq\nu\nq\n1p\n' 'a\nb\n' \
    '4\n4\n? Warning: buffer modified\n'

# Something that exists, but can't be read, is not a new file.
printf 'a\nx\n.\nw\n' | $TOIT_RUN bin/ted.toit "$DIR" > "$DIR/out" 2> "$DIR/err"
status=$?
if [ $status != 1 ] || [ -s "$DIR/out" ] || ! grep -q "^Cannot read" "$DIR/err"; then
  echo "FAILED: reading a directory (exit code $status)"
  exitvalue=1
fi

exit $exitvalue
