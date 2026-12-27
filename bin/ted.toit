import dartino-regexp.regexp
import host.file
import host.pipe
import cli
import io
import .tree

main args/List -> int:
  if args.size > 0 and args[0] == "-l":
    args = args[1..]
  if args.size != 1:
    throw "Usage: ted <input file>"

  file-name := args[0]
  document := Document.empty

  if file.stat file-name:
    exception := catch: print (load_ file-name document)
    if exception:
      // Don't continue with an empty document, since writing that would
      // overwrite a file that the user hasn't seen.
      pipe.print-to-stderr "Cannot read '$file-name': $exception"
      exit 1
  else:
    // A new file, which is created when the document is written.
    pipe.print-to-stderr "$file-name: No such file"

  document.current-line = document.line-count - 1

  input := pipe.stdin.in

  // Whether the previous command was a 'q' that was refused, because there were
  // unsaved changes.  Repeating it quits anyway.
  quit-refused := false

  while line := input.read-line:
    if line == "Q": return 0
    if line == "q":
      if not document.modified or quit-refused: return 0
      print "? Warning: buffer modified"
      quit-refused = true
      continue
    quit-refused = false

    // Write and quit.
    quit := line == "wq" or line.starts-with "wq "
    if quit: line = "w$line[2..]"

    document = document.run-command input line --file-name=file-name --on-error=: | message |
      print "? $message"
      continue
    if quit: return 0

  if document.modified: print "?"  // Emulate exiting question mark of ed.
  return 0

// Loads the file into the empty document, and returns the number of bytes.
load_ file-name/string document/Document -> int:
  bytes := 0
  file-stream := file.Stream.for-read file-name
  try:
    stream := file-stream.in
    while line := stream.read-line --keep-newline:
      // Only remove the newline, so that a carriage return before it survives
      // when the file is written.
      if line.ends-with "\n": line = line[..line.size - 1]
      // While loading we modify the document in place.
      document.root = Node.append document.root line
      if document.root is BinaryNode:
        document.root = document.root.rebalance 20
      bytes += line.size + 1
  finally:
    file-stream.close
  return bytes

is-decimal_ str/string -> bool:
  if str.size == 0: return false
  str.do:
    if it is not int: return false
    if not '0' <= it <= '9': return false
  return true

is-command-char_ char/int? -> bool:
  if not char: return false
  if 'a' <= char <= 'z': return true
  if 'A' <= char <= 'Z': return true
  if char == '=': return true
  return false

class Document:
  // Null: Empty document.
  // String: Single-line document.
  // Node: Multi-line document.
  root := NullNode.instance
  previous /Document? := null
  next /Document?  := null
  current-line/int := 0
  modified := false

  dump_ -> string:
    if root is string: return root
    return root.dump_

  constructor .root .previous:
    modified = previous ? previous.modified : false

  constructor left right .previous:
    modified = previous ? previous.modified : false
    if left is NullNode:
      root = right
    else if right is NullNode:
      root = left
    else:
      root = BinaryNode left right

  static empty -> Document:
    return empty_

  static empty_ := Document NullNode.instance null

  append lines -> Document:
    if lines is not string and lines is not Node:
      throw "Invalid lines"
    if lines is NullNode: return this
    result /Document := Document root lines this
    next = result
    if result.root is Node: result.root = result.root.rebalance 20
    return result

  prepend lines -> Document:
    if lines is not string and lines is not Node:
      throw "Invalid lines"
    if lines is NullNode: return this
    result /Document := Document lines root this
    next = result
    if result.root is Node: result.root = result.root.rebalance 20
    return result

  line-count -> int:
    if root is string: return 1
    return root.line-count

  line-at number/int -> string:
    if root is NullNode:
      throw "Empty document"
    if root is string:
      if number != 0: throw "Invalid line number"
      return root
    return root.line number

  static line-count_ thing -> int:
    if thing is string: return 1
    return thing.line-count

  insert lines at/int -> Document:
    if at == 0: return prepend lines
    line-count := line-count_ root
    if at == line-count: return append lines
    if not 0 < at < line-count: throw "Invalid at"
    left := Node.range root 0 at
    right := Node.range root at line-count
    result := Document left (BinaryNode lines right) this
    next = result
    return result

  do node [block] -> none:
    if node is string:
      block.call node
      return
    node.do block

  run-command input command/string --file-name/string [--on-error] -> Document:
    state := State current-line line-count this
    parser := CommandParser command state
    c/Command := parser.parse on-error
    from := c.from
    to := c.to
    command = c.command

    is-global := command.size > 1 and (command[0] == 'g' or command[0] == 'v')
    more-lines := []
    if is-global:
      // Read the whole command list before reporting any errors, so that the
      // rest of it is not run as separate commands.
      while ends-with-continuation_ (more-lines.is-empty ? command : more-lines.last):
        line := input.read-line
        if more-lines.is-empty:
          command = command[..command.size - 1]
        else:
          more-lines[more-lines.size - 1] = more-lines.last[..more-lines.last.size - 1]
        if not line: break
        more-lines.add line

    if not from or not to:
      on-error.call "Unknown command: '$command'"
      unreachable
    // Text can be appended after line 0, but other commands need real lines.
    // Internally 'from' is 0-based, and 'to' is non-inclusive.
    is-write := command == "w" or command.starts-with "w "
    valid := command == "a"
        ? 0 <= to <= line-count
        : 0 <= from < to <= line-count
    // An empty document can be written.
    if is-write and line-count == 0 and from == 0 and to == 0: valid = true
    if not valid:
      on-error.call "Invalid address"
      unreachable

    if command == "a": from = to
    left := Node.range root 0 from
    right := Node.range root to line-count
    old-lines := Node.range root from to

    if is-write:
      name := command[1..].trim
      if name == "": name = file-name
      if name.starts-with "!":
        on-error.call "Writing to a command is not supported"
        unreachable
      buffer := io.Buffer
      do old-lines: | line/string |
        buffer.write line
        buffer.write "\n"
      exception := catch: file.write-contents buffer.bytes --path=name
      if exception:
        on-error.call "Cannot write '$name': $exception"
        unreachable
      print buffer.size
      if from == 0 and to == line-count: modified = false
      return this  // No change to document.

    // Print the range.
    if command == "p":
      do old-lines: print it
      current-line = to - 1
      return this  // No change to document.
    if command == "n":
      do old-lines: | line |
        print "$(from + 1)\t$line"
        from++
      current-line = to - 1
      return this  // No change to document.
    if command == "D":
      // Dump document tree.
      if old-lines is string:
        print old-lines
      else:
        print old-lines.dump_
      return this  // No change to document.
    if command == "d":
      result := Document left right this
      next = result
      result.current-line = Node.line-count left
      if right is NullNode: result.current-line--
      result.modified = true
      return result
    if command == "a" or command == "c":
      left = Node.append left (read-text_ input)
      result := Document left right this
      next = result
      result.current-line = (Node.line-count left) - 1
      if result.current-line < 0: result.current-line = 0
      result.modified = true
      return result
    if command == "j":
      to-join := []
      do old-lines: to-join.add it
      replacement := to-join.join ""
      left = Node.append left replacement
      result := Document left right this
      next = result
      result.current-line = (Node.line-count left) - 1
      result.modified = true
      return result
    if command.starts-with "s" and command.size > 2:
      substitution := parse-substitute command[1..] on-error
      last-matched-line/int? := null
      line-no := from - 1
      lines := Node.substitute old-lines: | line/string |
        line-no++
        substituted := substitution.apply line
        if substituted: last-matched-line = line-no
        substituted or line
      result := Document (Node.append left lines) right this
      if last-matched-line:
        result.current-line = last-matched-line
      else:
        on-error.call "No substitution"
      result.modified = true
      return result
    if is-global:
      return run-global_ left old-lines right command more-lines --from=from on-error
    if command == "":
      // Just moves to the numbered line and prints it.
      current-line = to - 1  // Internal lines are 0-based.
      print
          line-at current-line
      // Setting the current line does not create a new version of the
      // document.
      return this

    on-error.call "Unknown command: '$command'"
    unreachable

  /**
  Runs a 'g' or 'v' command on $old-lines, which are the lines between $left
    and $right.  The first of them has the zero-based line number $from.
  The $more-lines are the rest of the command list, which was continued with
    backslashes.

  Only supports commands that depend on nothing but the matching line.  They
    can be run in a single pass over the tree, without looking up the lines by
    number, and without creating intermediate documents.
  */
  run-global_ left old-lines right command/string more-lines/List --from/int [on-error] -> Document:
    invert := command[0] == 'v'
    divider := command[1]
    if divider >= 'A' or divider == ' ':
      on-error.call "Invalid regexp delimiter"
      unreachable
    end := get-regexp-end command 2 --divider=divider on-error
    if end == 2:
      on-error.call "Empty regular expression"
      unreachable
    re := compile-regexp_ command[2..end] --case-sensitive on-error
    matches := : | line/string | (re.has-matching line) != invert

    line-command := command[end + 1..]
    // The current line is the matching line, so these addresses do nothing.
    if line-command.starts-with ".,.":
      line-command = line-command[3..]
    else if line-command.starts-with ".":
      line-command = line-command[1..]
    if line-command == "" and more-lines.is-empty: line-command = "p"

    replacement := NullNode.instance
    if line-command == "c":
      // The text is the rest of the command list, or ends at a single dot.
      while not more-lines.is-empty:
        line := more-lines.first
        more-lines = more-lines[1..]
        if line == ".": break
        replacement = Node.append replacement line
    if not more-lines.is-empty:
      on-error.call "Only one command is supported after '$command[..1]'"
      unreachable

    if line-command == "p" or line-command == "n":
      line-no := from
      do old-lines: | line/string |
        if matches.call line:
          print (line-command == "n" ? "$(line-no + 1)\t$line" : line)
          current-line = line-no
        line-no++
      return this  // No change to document.

    substitution/Substitution? := null
    if line-command.starts-with "s" and line-command.size > 2:
      substitution = parse-substitute line-command[1..] --default-regexp=re on-error
    else if line-command != "c" and line-command != "d":
      on-error.call "Unsupported command after '$command[..1]': '$line-command'"
      unreachable

    changed := false
    new-current-line/int? := null
    // The line number in the new document.
    line-no := from
    lines := Node.substitute old-lines: | line/string |
      new-line/any := line  // A string or a Node.
      if matches.call line:
        if substitution:
          substituted := substitution.apply line
          if substituted:
            new-line = substituted
            changed = true
        else:
          new-line = replacement
          changed = true
        // The last of the new lines, or the line after a deleted line.
        new-current-line = line-no + (max 0 (Node.line-count new-line) - 1)
      line-no += Node.line-count new-line
      new-line

    if not changed:
      if new-current-line: current-line = new-current-line
      return this

    result := Document (Node.append left lines) right this
    next = result
    // The replacement text can make the tree deeper.
    if line-command == "c": result.root = Node.rebalance result.root 20
    result.current-line = min new-current-line (result.line-count - 1)
    result.modified = true
    return result

// Whether the line ends with a backslash that is not itself escaped.
ends-with-continuation_ line/string -> bool:
  backslashes := 0
  while backslashes < line.size and line[line.size - 1 - backslashes] == '\\':
    backslashes++
  return backslashes % 2 == 1

// Reads the text for a command, up to a line with a single dot.
// Returns a string or a Node.
read-text_ input:
  text := NullNode.instance
  while line := input.read-line:
    if line == ".": break
    text = Node.append text line
  return text

DEFAULT-ADDRESS_ ::= {
  'a': ".",
  'c': ".,.",
  'd': ".,.",
  'g': "1,\$",
  'G': "1,\$",
  'i': ".",
  'j': ".,.+1",
  'k': ".",
  'l': ".,.",
  'm': ".,.",
  'n': ".,.",
  'p': ".,.",
  'r': "\$",
  's': ".,.",
  't': ".,.",
  'v': "1,\$",
  'V': "1,\$",
  'w': "1,\$",
  'z': ".+1",
  '=': "\$",
}

class State:
  current-line/int := ?
  line-count/int
  document/Document

  constructor .current-line .line-count .document:

class CommandParser:
  pos := 0
  line/string
  state/State

  constructor line/string .state:
    if line.size > 0 and is-command-char_ line[0]:
      this.line = (DEFAULT-ADDRESS_.get line[0] --if-absent=: "") + line
    else:
      this.line = line

  parse [on-error] -> Command:
    if consume '%':
      return Command.private_ 1 state.line-count line[pos..]
    from/int? := ?
    to/int? := ?
    if consume ';':
      from = state.current-line + 1
      to = parse-range-part
      if not to: to = state.line-count
    else if consume ',':
      from = 1
      to = parse-range-part
      if not to: to = state.line-count
    else:
      from = parse-range-part
      if consume ';':
        state.current-line = from - 1
        to = parse-range-part
        if not to: to = from
      else if consume ',':
        to = parse-range-part
        if not to: to = from
      else:
        to = from
    return Command.private_ from to line[pos..]

  char -> int?:
    if pos >= line.size: return null
    return line[pos]

  consume c/int -> bool:
    if char == c:
      pos++
      return true
    return false

  on-digit -> bool:
    if pos >= line.size: return false
    return '0' <= line[pos] <= '9'

  parse-int -> int:
    start := pos
    while on-digit:
      pos++
    if pos == start: return 0
    // Too big for an integer, and certainly for a line number.
    if pos - start > 18: return 1 << 60
    return int.parse line[start..pos]

  parse-plus-part -> int:
    plus-part := 0
    if char == '-':
      while char == '-':
        plus-part--
        pos++
      if on-digit: plus-part -= parse-int - 1
    else if char == '+':
      while char == '+':
        plus-part++
        pos++
      if on-digit: plus-part += parse-int - 1
    return plus-part

  // Parses the range part and returns the 1-based literal line number.
  parse-range-part -> int?:
    base/int := ?
    if on-digit:
      base = parse-int
    else if consume '$':
      base = state.line-count
    else if consume '.':
      base = state.current-line + 1  // Add 1 because current-line is 0-based.
    else:
      if char == '+' or char == '-':
        base = state.current-line + 1
      else:
        return null
    return base + parse-plus-part

class Command:
  from/int?
  to/int?
  command/string

  constructor.private_ f/int? .to .command:
    from = f ? f - 1 : null

// Calls the block for each match, and returns whether there were any.
// Like in ed and sed, an empty match directly after another match is ignored.
all-matches_ re/regexp.RegExp line/string [block] -> bool:
  previous-end := -1
  return re.all-matches line 0: | match/regexp.Match |
    if match.index != match.end-index or match.index != previous-end:
      previous-end = match.end-index
      block.call match

nth-match_ re/regexp.RegExp line/string n/int -> regexp.Match?:
  counter := 1
  all-matches_ re line: | match/regexp.Match |
    if counter++ == n:
      return match
  return null

parse-flag_ character/string flags/string [update] -> bool:
  idx := flags.index-of character
  if idx == -1: return false
  update.call flags[..idx] + flags[idx + 1..]
  return true

parse-number-flag_ flags/string [update] -> int:
  for i := 0; i < flags.size; i++:
    if '1' <= flags[i] <= '9':
      j := i + 1
      for ; j < flags.size; j++:
        if not '0' <= flags[j] <= '9': break
      update.call flags[..i] + flags[j..]
      return int.parse flags[i..j]
  return 1

get-regexp-end s/string i/int --divider/int [on-error] -> int:
  after-backslash := false
  for ; i < s.size; i++:
    if after-backslash:
      after-backslash = false
      continue
    if s[i] == '\\':
      after-backslash = true
      continue
    if s[i] == divider:
      break
  if i == s.size:
    on-error.call "No closing delimiter"
    unreachable
  return i

compile-regexp_ re/string --case-sensitive/bool [on-error] -> regexp.RegExp:
  exception := catch:
    return regexp.RegExp.sed re --case-sensitive=case-sensitive
  on-error.call "Invalid regular expression: $exception"
  unreachable

class Substitution:
  re/regexp.RegExp
  replacer/Lambda
  // Whether to replace all matches, or just the one given by $match-number.
  global/bool
  match-number/int

  constructor .re .replacer --.global --.match-number:

  // Returns the new line, or null if there was no match.
  apply line/string -> string?:
    if not global:
      match/regexp.Match? := nth-match_ re line match-number
      if not match: return null
      return line[..match.index] + (replacer.call match) + line[match.end-index..]
    output := ""
    position := 0
    found/bool := all-matches_ re line: | match/regexp.Match |
      output += line[position .. match.index]
      output += replacer.call match
      position = match.end-index
    if not found: return null
    return output + line[position..]

// Parses the part of a substitute command that comes after the 's'.
// The $default-regexp is used if the regular expression is empty.
parse-substitute s/string --default-regexp/regexp.RegExp?=null [on-error] -> Substitution:
  divider := s[0]
  if divider >= 'A':
    on-error.call "Invalid regexp delimiter"
    unreachable
  i := get-regexp-end s 1 --divider=divider on-error

  re := s[1..i]

  repl /string := ?
  flags /string := ?
  backslash-found := false
  case-sensitive /bool := ?

  if i + 1 == s.size:
    repl = ""
    flags = ""
    case-sensitive = true
  else:
    // Quick parse of the replacement string to find its extent.
    start := i + 1
    post-backslash := false
    for i = start; i < s.size; i++:
      if post-backslash:
        post-backslash = false
      else if s[i] == '\\':
        post-backslash = true
        backslash-found = true
      else if s[i] == divider:
        break
    if post-backslash:
      on-error.call "Ends with backslash"
      unreachable
    repl = s[start..i]
    flags = (i == s.size) ? "" : s[i + 1 ..]
    case-sensitive = not (parse-flag_ "i" flags: flags = it)

  // Compile the regexp.
  parsed/regexp.RegExp := (re == "" and default-regexp)
      ? default-regexp
      : compile-regexp_ re --case-sensitive=case-sensitive on-error
  number-of-captures := parsed.number-of-captures

  // Now we have parsed the regexp and know the number of captures we can parse
  // the replacement string for real.
  replacer /Lambda := ?
  if not backslash-found:
    replacer = :: repl
  else:
    replacer = parse-replace-string_ repl number-of-captures

  global := parse-flag_ "g" flags: flags = it
  match-number := 1
  if not global: match-number = parse-number-flag_ flags: flags = it
  if flags != "":
    on-error.call "Invalid flags: '$flags'"
    unreachable
  return Substitution parsed replacer --global=global --match-number=match-number

parse-replace-string_ repl/string number-of-captures/int -> Lambda:
  chars /List? := []
  capture-found := false
  after-backslash := false
  for i := 0 ; i < repl.size; i++:
    if after-backslash:
      after-backslash = false
      valid-capture := false
      j := i
      while j < repl.size and '0' <= repl[j] <= '9' and j - i < 10:
        j++
      if j != i:
        capture-number := int.parse repl[i..j]
        if 0 < capture-number <= number-of-captures:
          i = j - 1
          chars.add -capture-number
          capture-found = true
          valid-capture = true
      if not valid-capture:
        chars.add repl[i]
      continue
    if repl[i] == '\\':
      after-backslash = true
      continue
    if chars: chars.add repl[i]
  if not capture-found:
    substitution := ByteArray chars.size: chars[it]
    str := substitution.to-string
    return :: str
  else:
    return construct-replace-function chars

construct-replace-function chars/List -> Lambda:
  // Always one more string than index.
  strings := []
  indexes := []
  start := 0
  for i := 0; i < chars.size; i++:
    if chars[i] < 0:
      substitution := ByteArray i - start: chars[start + it]
      strings.add substitution.to-string
      indexes.add chars[i]
      start = i + 1
  substitution := ByteArray chars.size - start: chars[start + it]
  strings.add substitution.to-string
  return :: | match/regexp.Match |
    result := []
    for i := 0; i < strings.size - 1; i++:
      result.add strings[i]
      // A group that didn't take part in the match is replaced with nothing.
      result.add (match[-indexes[i]] or "")
    result.add strings[strings.size - 1]
    result.join ""  // Return value of lambda.
