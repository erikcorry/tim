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
  document := Document.empty file-name

  if file.stat file-name:
    exception := catch: document = Document.load file-name
    if exception:
      // Don't continue with an empty document, since writing that would
      // overwrite a file that the user hasn't seen.
      pipe.print-to-stderr "Cannot read '$file-name': $exception"
      exit 1
  else:
    // A new file, which is created when the document is written.
    pipe.print-to-stderr "$file-name: No such file"

  input := pipe.stdin.in

  // Whether the previous command was a 'q' or 'e' that was refused, because there
  // were unsaved changes.  Repeating it does it anyway.
  refused := false

  editor := EditorState_

  while line := input.read-line:
    line = line.trim --left
    if line == "Q": return 0
    is-edit := line == "e" or line.starts-with "e "
    if (line == "q" or is-edit) and document.is-modified and not refused:
      report-error_ MODIFIED-WARNING_
      refused = true
      continue
    refused = false
    if line == "q": return 0
    if is-edit: line = "E$line[1..]"

    // Write and quit.
    quit := line == "wq" or line.starts-with "wq "
    if quit: line = "w$line[2..]"

    document = document.run-command input line --editor=editor --on-error=: | message |
      report-error_ message
      continue
    if quit: return 0
    document.print-suffix_ editor.print-suffix: report-error_ it

  if document.is-modified: print "?"  // Emulate exiting question mark of ed.
  return 0

MODIFIED-WARNING_ ::= "Warning: buffer modified"

report-error_ message -> none:
  print "? $message"

// Loads the file into the empty document, and returns the number of bytes.
load_ file-name/string document/Document -> int:
  bytes := 0
  // While loading we modify the document in place.
  add := : | lines size/int |
    document.root = Node.append document.root lines
    if document.root is BinaryNode:
      document.root = document.root.rebalance 20
    bytes += size + 1
  file-stream := file.Stream.for-read file-name
  try:
    stream := file-stream.in
    // Small files have a node for each line.
    SINGLE-LINES_.repeat:
      line := stream.read-line --keep-newline
      if not line: return bytes
      // Only remove the newline, so that a carriage return before it survives
      // when the file is written.
      if line.ends-with "\n": line = line[..line.size - 1]
      add.call line line.size
    // The rest of a big file is read in larger and larger pieces.
    size := MIN-LINES-SIZE_
    while lines := read-lines_ stream size:
      add.call (LinesNode.create lines) lines.size
      size = min (size * 2) MAX-LINES-SIZE_
  finally:
    file-stream.close
  return bytes

SINGLE-LINES_ ::= 100
MIN-LINES-SIZE_ ::= 1 << 10
MAX-LINES-SIZE_ ::= 1 << 15

// Reads some whole lines, of about the given size, or a single line if it is
// longer than that.  The last newline is skipped.  Returns null at the end.
read-lines_ stream/io.Reader size/int -> ByteArray?:
  available := (stream.try-ensure-buffered size) ? size : stream.buffered-size
  if available == 0: return null
  bytes := stream.peek-bytes available
  end := available - 1
  while end >= 0 and bytes[end] != '\n': end--
  if end < 0: end = stream.index-of '\n'
  has-newline := end >= 0
  result := stream.read-bytes (has-newline ? end : stream.buffered-size)
  if has-newline: stream.skip 1
  if not result.is-valid-string-content: throw "ILLEGAL_UTF_8"
  return result

append-to-file_ file-name/string bytes/ByteArray -> none:
  stream := file.Stream file-name (file.WRONLY | file.APPEND | file.CREAT) 0b110_110_110
  try:
    stream.out.write bytes
  finally:
    stream.close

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
  if char == '=' or char == '#': return true
  return false

// The file that is being edited.  It is shared by all versions of the document,
// until another file is loaded.
class EditedFile_:
  name/string := ?
  // The version of the document that was last read or written.
  saved/Document? := null

  constructor .name:

class Document:
  // Null: Empty document.
  // String: Single-line document.
  // Node: Multi-line document.
  root := NullNode.instance
  // The version before the last change, for undo.
  previous /Document? := null
  // The version after the next change, for redo.  If there is a new change after
  // an undo it is replaced.
  next /Document?  := null
  // Each version remembers the last current line it had, so an undo goes back to
  // the line where the change was made from.
  current-line/int := 0
  // Since this belongs to the version, undoing an 'e' also goes back to the
  // previous file name.  Otherwise the text could be written to the wrong file.
  edited-file/EditedFile_

  dump_ -> string:
    if root is string: return root
    return root.dump_

  // Creates a new version of the previous document.
  constructor .root previous/Document:
    this.previous = previous
    edited-file = previous.edited-file

  constructor left right previous/Document:
    this.previous = previous
    edited-file = previous.edited-file
    if left is NullNode:
      root = right
    else if right is NullNode:
      root = left
    else:
      root = BinaryNode left right

  constructor.empty file-name/string:
    edited-file = EditedFile_ file-name
    current-line = -1
    edited-file.saved = this

  // Loads the file, and prints the number of bytes.
  static load file-name/string -> Document:
    document := Document.empty file-name
    print (load_ file-name document)
    document.current-line = document.line-count - 1
    return document

  is-modified -> bool:
    return not identical this edited-file.saved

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

  /**
  Returns the zero-based number of the next line that matches the regular
    expression, or null if there is none.
  The search starts after the $current line, or before it if $backwards is true.
    It wraps around, and looks at the $current line last.  If $current is -1, a
    forward search starts with the first line.
  */
  search re/LineRegExp --backwards/bool current/int -> int?:
    count := line-count
    current = min current (count - 1)
    if backwards:
      start := max 0 current
      Node.do-matching-reversed (Node.range root 0 start) re 0: return it
      Node.do-matching-reversed (Node.range root start count) re start: return it
    else:
      start := current + 1
      Node.do-matching (Node.range root start count) re start: return it
      Node.do-matching (Node.range root 0 start) re 0: return it
    return null

  do node [block] -> none:
    if node is string:
      block.call node
      return
    node.do block

  // Prints the current line in the way given by a print suffix.
  print-suffix_ suffix/string [on-error] -> none:
    if suffix == "": return
    if line-count == 0:
      on-error.call "Invalid address"
      return
    print-line_ current-line (line-at current-line) --format=suffix

  // The format is like the result of $parse-print-suffix_.
  static print-line_ line-number/int line/string --format/string -> none:
    numbered := format.contains "n"
    if format.contains "l": line = escape-line_ line --column=(numbered ? 8 : 0)
    print (numbered ? "$(line-number + 1)\t$line" : line)

  /**
  Runs the $command, and returns the resulting document.
  Text for the command is read from the $input.
  If the command has a print suffix, then it is left in the $editor, and the
    caller must use it on the resulting document.
  The $editor has the state that is kept between commands.
  The $global is given if the command is run by a 'g' or 'v' command.
  */
  run-command input command/string --editor/EditorState_ --global/GlobalState_?=null [--on-error] -> Document:
    editor.print-suffix = ""
    // An empty line goes to the next line.
    command = command.trim --left
    if command == "": command = "+"
    // In a command list, 'z' starts with the current line, and not the next one.
    if global and command.starts-with "z": command = ".$command"
    state := State this editor
    parser := CommandParser command state
    c/Command := parser.parse
    from := c.from
    to := c.to
    command = c.command

    is-global := command.size > 1 and (command[0] == 'g' or command[0] == 'v')
    more-lines := []
    if is-global and global:
      on-error.call "Cannot use '$command[..1]' in a command list"
      unreachable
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
    if command.starts-with "s":
      // Also before reporting any errors.
      command = read-replacement_ command input --in-list=(global != null)

    // If the command is 'p', 'n' or 'l', then a suffix changes how the range is
    // printed, instead of printing another line.
    print-format := parse-print-command_ command
    if command.size > 1 and "acdijuUxy=".contains command[..1]:
      suffix := parse-print-suffix_ command[1..]
      if suffix:
        command = command[..1]
        editor.print-suffix = suffix

    if command == "u" or command == "U":
      if global:
        on-error.call "Cannot use '$command' in a command list"
        unreachable
      if from or to or parser.error:
        on-error.call (parser.error or "Unexpected address")
        unreachable
      version := command == "u" ? previous : next
      if not version:
        on-error.call "Nothing to $(command == "u" ? "undo" : "redo")"
        unreachable
      // Show that we are now editing another file.
      if not identical version.edited-file edited-file: print version.edited-file.name
      return version

    is-edit := command == "e" or command == "E" or command.starts-with "e " or command.starts-with "E "
    if is-edit or command == "f" or command.starts-with "f ":
      if from or to or parser.error:
        on-error.call (parser.error or "Unexpected address")
        unreachable
      name := command[1..].trim
      if name.starts-with "!":
        on-error.call "Cannot use a command as a file"
        unreachable
      if not is-edit:
        if name != "": edited-file.name = name
        print edited-file.name
        return this  // No change to document.
      if command[0] == 'e' and is-modified:
        on-error.call MODIFIED-WARNING_
        unreachable
      if name == "": name = edited-file.name
      result/Document? := null
      if file.stat name:
        exception := catch: result = Document.load name
        if exception:
          on-error.call "Cannot read '$name': $exception"
          unreachable
      else:
        // A new file, which is created when the document is written.
        report-error_ "$name: No such file"
        result = Document.empty name
      result.previous = this
      next = result
      return result

    if parser.error:
      on-error.call parser.error
      unreachable
    if not from or not to:
      on-error.call "Unknown command: '$command'"
      unreachable
    // Text can be appended after line 0, but other commands need real lines.
    // Internally 'from' is 0-based, and 'to' is non-inclusive.
    is-append := command == "W" or command.starts-with "W "
    is-write := is-append or command == "w" or command.starts-with "w "
    is-read := command == "r" or command.starts-with "r "
    is-insertion := command == "a" or command == "i" or command == "x" or is-read
    valid := is-insertion
        ? 0 <= to <= line-count and -1 <= from and (from < line-count or (line-count == 0 and from == 0))
        : 0 <= from < to <= line-count
    // For 'z', or a line to go to, only the last address matters, as in '0;/re/'.
    if command == "" or command.starts-with "z":
      from = to - 1
      valid = 0 <= from < line-count
    // Only the last address matters, and it can be line 0.
    if command.starts-with "k":
      from = to - 1
      valid = 0 <= from < line-count
    is-comment := command.starts-with "#"
    if command == "=" or is-comment: valid = 0 <= to <= line-count
    // An empty document can be written.
    if is-write and line-count == 0 and from == 0 and to == 0: valid = true
    if not valid:
      on-error.call "Invalid address"
      unreachable

    if is-comment: return this

    if command == "=":
      print to
      return this  // No change to document.

    addressed-line := to - 1
    // Inserting before a line is the same as appending to the previous one.
    if command == "i" and to > 0: to--
    if is-insertion: from = to
    old-lines := Node.range root from to

    if is-write:
      name := command[1..].trim
      if name == "": name = edited-file.name
      if name.starts-with "!":
        on-error.call "Writing to a command is not supported"
        unreachable
      buffer := io.Buffer
      Node.write old-lines buffer
      exception := catch:
        if is-append:
          append-to-file_ name buffer.bytes
        else:
          file.write-contents buffer.bytes --path=name
      if exception:
        on-error.call "Cannot write '$name': $exception"
        unreachable
      print buffer.size
      if from == 0 and to == line-count: edited-file.saved = this
      return this  // No change to document.

    if is-read:
      name := command[1..].trim
      if name == "": name = edited-file.name
      if name.starts-with "!":
        on-error.call "Reading from a command is not supported"
        unreachable
      loaded := Document.empty name
      exception := catch: print (load_ name loaded)
      if exception:
        on-error.call "Cannot read '$name': $exception"
        unreachable
      if loaded.line-count == 0:
        go-to-addressed-line_ addressed-line
        return this  // No change to document.
      return put_ root loaded.root to

    // Print the range.
    if print-format:
      do old-lines: | line/string |
        print-line_ from line --format=print-format
        from++
      current-line = to - 1
      return this  // No change to document.
    if command.starts-with "z":
      // Print a screen, starting with the addressed line.
      i := 1
      while i < command.size and '0' <= command[i] <= '9': i++
      count := editor.screen-lines
      // More digits than this can't be a sensible number of lines.
      if i > 1: count = i > 10 ? 0 : int.parse command[1..i]
      format := parse-print-suffix_ command[i..]
      if count == 0 or not format:
        on-error.call "Invalid number of lines: '$command[1..]'"
        unreachable
      editor.screen-lines = count
      from = to - 1
      to = min (from + count) line-count
      do (Node.range root from to): | line/string |
        print-line_ from line --format=format
        from++
      current-line = to - 1
      return this  // No change to document.
    if command.starts-with "k":
      mark := command.size > 1 ? (mark-bit_ command[1]) : null
      if not mark:
        on-error.call "Invalid mark: '$command[1..]'"
        unreachable
      suffix := parse-print-suffix_ command[2..]
      if not suffix:
        on-error.call "Invalid command suffix: '$command[2..]'"
        unreachable
      editor.print-suffix = suffix
      // Like the current line, the marks belong to this version of the document,
      // and setting one is not a change that can be undone.
      root = Node.set-mark root (to - 1) mark
      return this  // No change to the text.
    if command == "D":
      // Dump document tree.
      if old-lines is string:
        print old-lines
      else:
        print old-lines.dump_
      return this  // No change to document.
    if command == "y":
      editor.cut old-lines
      return this  // No change to document.
    if command == "x":
      if not editor.cut-buffer:
        on-error.call "Nothing to put"
        unreachable
      return put_ root editor.cut-buffer to
    if command.starts-with "m" or command.starts-with "t":
      destination := parser.parse-destination command[1..]
      is-move := command[0] == 'm'
      // Lines can't be moved into themselves.
      if parser.error or not destination or not 0 <= destination <= line-count or (is-move and from < destination < to):
        on-error.call (parser.error or "Invalid destination")
        unreachable
      editor.print-suffix = parser.print-suffix
      // Lines that are moved or copied are not visited by a 'g' command.
      lines := Node.remove-unvisited old-lines
      if is-move and (destination == from or destination == to):
        // The lines are already there, so there is no change to the document.
        if global: root = Node.replace root from to lines
        current-line = to - 1
        return this
      if not is-move: return put_ root lines destination
      if destination >= to: destination -= to - from
      return put_ (Node.replace root from to NullNode.instance) lines destination
    if command == "d":
      editor.cut old-lines
      result := Document (Node.replace root from to NullNode.instance) this
      next = result
      result.current-line = from
      if to == line-count: result.current-line--
      return result
    if command == "a" or command == "i" or command == "c":
      text := read-text_ input
      if text is NullNode and command != "c":
        go-to-addressed-line_ addressed-line
        return this  // No change to document.
      if command == "c":
        editor.cut old-lines
        text = Node.inherit-marks old-lines text
      result := Document (Node.replace root from to text) this
      next = result
      result.current-line = from + (Node.line-count text) - 1
      // If the lines were just deleted, go to the line after them.
      if command == "c" and text is NullNode and to < line-count: result.current-line++
      return result
    if command == "j":
      if to - from == 1: return this  // Nothing to join.
      editor.cut old-lines
      result := Document (Node.replace root from to (Node.join old-lines)) this
      next = result
      result.current-line = from
      return result
    if command.starts-with "s":
      substitution := global
          ? global.substitution command[1..] on-error
          : parse-substitute command[1..] --editor=editor on-error
      editor.use-substitution substitution --is-repeat=(is-repeat_ command[1..])
      editor.print-suffix = substitution.print-suffix
      last-matched-line/int? := null
      // The number of lines that were added.
      added := 0
      lines := Node.substitute old-lines (CandidateMatcher_ substitution.re) from: | line-no/int line leaf |
        substituted := substitution.apply leaf
        if substituted:
          added += (Node.line-count substituted) - 1
          last-matched-line = line-no + added
          editor.cut leaf
        substituted  // Null if the line is unchanged.
      if not last-matched-line:
        // A 'g' command continues with the next command.
        if global: return this
        on-error.call "No substitution"
        unreachable
      result := Document (Node.replace root from to lines) this
      next = result
      // Lines that were split can make the tree deeper.
      if substitution.is-multi-line: result.root = Node.rebalance result.root 20
      result.current-line = last-matched-line
      return result
    if is-global:
      return run-global_ old-lines command more-lines --from=from --to=to --editor=editor on-error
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

  // For a command that could have added lines after the $line, but didn't.
  go-to-addressed-line_ line/int -> none:
    // There is no line 0 to go to, unless the document is empty.
    current-line = min (max 0 line) (line-count - 1)

  // Returns a new document with the lines after the first $at lines of the root.
  // The lines keep their marks, except for those that are already in the root.
  put_ new-root lines at/int -> Document:
    lines = Node.remove-marks lines (Node.marks new-root)
    result := Document (Node.limit-depth (Node.replace new-root at at lines)) this
    next = result
    result.current-line = at + (Node.line-count lines) - 1
    return result

  /**
  Runs a 'g' or 'v' command on $old-lines, which are the lines from $from to
    $to (zero-based, $to is non-inclusive).
  The $more-lines are the rest of the command list, which was continued with
    backslashes.

  Commands that depend on nothing but the matching line are run in a single
    pass over the tree, without looking up the lines by number, and without
    creating intermediate documents.  The rest are left to $run-general-global_.
  */
  run-global_ old-lines command/string more-lines/List --from/int --to/int --editor/EditorState_ [on-error] -> Document:
    invert := command[0] == 'v'
    divider := command[1]
    if divider >= 'A' or divider == ' ':
      on-error.call "Invalid regexp delimiter"
      unreachable
    end := get-regexp-end command 2 --divider=divider on-error
    line-command := command[end + 1..]
    case-sensitive := not line-command.starts-with "I"
    if not case-sensitive: line-command = line-command[1..]
    re := editor.compile command[2..end] --case-sensitive=case-sensitive on-error
    matcher/LineMatcher := invert ? (InvertedMatcher_ re) : re

    line-command = line-command.trim --left
    commands := [line-command] + more-lines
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
    else if line-command.starts-with "s":
      reader := ListReader_ more-lines
      line-command = read-replacement_ line-command reader --in-list
      more-lines = reader.rest
    if not more-lines.is-empty:
      return run-general-global_ commands editor matcher --from=from --to=to

    print-format := parse-print-command_ line-command
    if print-format:
      Node.do-matching old-lines matcher from: | line-no/int line/string |
        print-line_ line-no line --format=print-format
        current-line = line-no
      return this  // No change to document.

    substitution/Substitution? := null
    // If there is nothing to repeat it is only an error if there is a match.
    if line-command.starts-with "s" and (editor.last-substitution or not is-repeat_ line-command[1..]):
      substitution = parse-substitute line-command[1..] --editor=editor on-error
      // The substitution has only been used if there is a matching line.
      editor.last-regexp = re
    else if line-command != "c" and line-command != "d":
      return run-general-global_ commands editor matcher --from=from --to=to

    changed := false
    new-current-line/int? := null
    added := 0  // The number of lines that were added, which can be negative.
    lines := Node.substitute old-lines matcher from: | line-no/int line/string leaf |
      new-line/any := null  // A string or a Node, or null if unchanged.
      // The line number in the new document.
      line-no += added
      if substitution:
        new-line = substitution.apply leaf
        suffix := substitution.print-suffix
        // The line is printed even if it is unchanged, like in ed.
        if suffix != "":
          last := (Node.line-count (new-line or line)) - 1
          last-line := new-line is Node ? (new-line.line last) : (new-line or line)
          print-line_ (line-no + last) last-line --format=suffix
      else:
        new-line = Node.inherit-marks leaf replacement
      if new-line:
        changed = true
        editor.cut leaf
      last-added := (Node.line-count (new-line or line)) - 1
      // The last of the new lines, or the line after a deleted line.
      new-current-line = line-no + (max 0 last-added)
      added += last-added
      new-line

    if substitution and new-current-line:
      editor.use-substitution substitution --is-repeat=(is-repeat_ line-command[1..])

    if not changed:
      if new-current-line: current-line = new-current-line
      return this

    result := Document (Node.replace root from to lines) this
    next = result
    // The replacement text can make the tree deeper.
    if line-command == "c" or (substitution and substitution.is-multi-line):
      result.root = Node.rebalance result.root 20
    result.current-line = min new-current-line (result.line-count - 1)
    return result

  /**
  Runs a list of $commands on each line from $from to $to that the $matcher
    accepts.

  The commands can change any part of the document.  The lines that have not
    been tested yet are in an $Unvisited node in the tree, so there is no list
    of line numbers that would have to be updated.

  If there is an error in a command it is reported, and the changes made up to
    then are kept, like in ed.
  */
  run-general-global_ commands/List editor/EditorState_ matcher/LineMatcher --from/int --to/int -> Document:
    state := GlobalState_ editor
    unvisited := Unvisited.wrap (Node.range root from to)
    first := Document (Node.replace root from to unvisited) this
    first.current-line = current-line
    // The first version has the same text as this one.
    if not is-modified: edited-file.saved = first
    document/Document := first
    error := null
    while not error:
      found := false
      document.root = Node.visit document.root 0 matcher: | line-number |
        found = true
        document.current-line = line-number
      if not found: break
      document = document.run-list_ commands state: error = it
      // Forget the intermediate documents, so that they can be freed, and the
      // whole command is undone in one step.
      if not identical document first: document.previous = this
      document.root = Node.limit-depth document.root

    if error: report-error_ error
    // The print suffixes of the commands in the list have been used.
    editor.print-suffix = ""

    // It can also have been written by the command list.
    if not first.is-modified: edited-file.saved = this
    if identical document first:
      current-line = document.current-line
      // The commands can have set marks.
      root = Node.remove-unvisited document.root
      return this  // No change to document.
    document.root = Node.remove-unvisited document.root
    next = document
    return document

  // Runs the commands.  On error, calls the block with the message, and returns
  // the document as it was before the failing command.
  run-list_ commands/List state/GlobalState_ [on-error] -> Document:
    result := this
    input := ListReader_ commands
    while command := input.read-line:
      // In a command list, an empty line prints the current line.
      if command.trim == "": command = "p"
      result = result.run-command input command --editor=state.editor --global=state --on-error=: | message |
        on-error.call message
        return result
      result.print-suffix_ state.editor.print-suffix: | message |
        on-error.call message
        return result
    return result

// Reads from a list of lines.
class ListReader_:
  lines_/List
  position_ := 0

  constructor .lines_:

  // The lines that have not been read.
  rest -> List: return lines_[position_..]

  read-line -> string?:
    if position_ == lines_.size: return null
    return lines_[position_++]

// State that is kept between commands, but is not part of the document.
class EditorState_:
  // The regular expression that was used last.  An empty one means this one.
  last-regexp/LineRegExp? := null
  // The substitution that an 's' without a regular expression repeats.
  last-substitution/Substitution? := null
  // The lines that were last yanked, changed or deleted: A string or a Node.
  // Since these are immutable, they are shared with the document.
  cut-buffer_ := null

  // The number of lines that 'z' prints, which is the last one that was given.
  screen-lines/int := 22

  // The print suffix of the last command, from $parse-print-suffix_.
  print-suffix/string := ""

  static MAX-CACHED_ ::= 100
  cache_/Map ::= {:}

  cut-buffer: return cut-buffer_

  // The lines are not visited by a 'g' command if they are put back later.
  cut lines -> none:
    cut-buffer_ = Node.remove-unvisited lines

  // Remembers the substitution, which has been run on at least one line.
  use-substitution substitution/Substitution --is-repeat/bool -> none:
    last-substitution = substitution
    // Repeating a substitution is not a use of its regular expression.
    if not is-repeat: last-regexp = substitution.re

  compile re/string --case-sensitive/bool [on-error] -> LineRegExp:
    if re == "":
      if not case-sensitive:
        on-error.call "Cannot ignore case without a regular expression"
        unreachable
      if not last-regexp:
        on-error.call "No previous regular expression"
        unreachable
    else:
      // A 'g' command can use the same expressions for each line.
      key := "$(case-sensitive ? "s" : "i")$re"
      if cache_.size > MAX-CACHED_: cache_.clear
      last-regexp = cache_.get key --init=:
        LineRegExp (compile-regexp_ re --case-sensitive=case-sensitive on-error)
    return last-regexp

// State that is shared by the commands that are run by a 'g' command.
class GlobalState_:
  editor/EditorState_
  // Avoids compiling the same regular expressions for each line.
  substitutions_/Map ::= {:}

  constructor .editor:

  substitution command/string [on-error] -> Substitution:
    if is-repeat_ command or (command.size > 1 and command[0] == command[1]):
      // Depends on the last substitution or regexp, so it can't be reused.
      return parse-substitute command --editor=editor on-error
    return substitutions_.get command --init=: parse-substitute command --editor=editor on-error

// The bit for the mark with the given name in the bitmaps of the nodes.  Returns
// null if the name is not a lower case letter.
mark-bit_ name/int? -> int?:
  if not name or not 'a' <= name <= 'z': return null
  return 1 << (name - 'a')

// Whether the line ends with a backslash that is not itself escaped.
ends-with-continuation_ line/string -> bool:
  backslashes := 0
  while backslashes < line.size and line[line.size - 1 - backslashes] == '\\':
    backslashes++
  return backslashes % 2 == 1

// Parses the letters that can follow a command to print the current line: 'p' to
// print it, 'n' to add the line number, and 'l' to escape special characters.
// Returns "p", "n", "l" or "nl", or the empty string if there is no suffix.
// Returns null if it is invalid.
parse-print-suffix_ suffix/string -> string?:
  rest := suffix
  numbered := parse-flag_ "n" rest: rest = it
  escaped := parse-flag_ "l" rest: rest = it
  parse-flag_ "p" rest: rest = it
  if rest != "": return null
  if suffix == "": return ""
  if numbered: return escaped ? "nl" : "n"
  return escaped ? "l" : "p"

// Parses a 'p', 'n' or 'l' command, perhaps with a suffix.  Returns the format
// for the lines, like $parse-print-suffix_, or null if it is something else.
parse-print-command_ command/string -> string?:
  if command == "" or not "pnl".contains command[..1]: return null
  suffix := parse-print-suffix_ command[1..]
  if not suffix: return null
  // The letter of the command can be repeated in the suffix.
  return suffix.contains command[..1]
      ? parse-print-suffix_ suffix
      : parse-print-suffix_ (command[..1] + (suffix == "p" ? "" : suffix))

ESCAPES_ ::= {
  '\\': "\\\\",
  '$': "\\\$",
  '\a': "\\a",
  '\b': "\\b",
  '\f': "\\f",
  '\r': "\\r",
  '\t': "\\t",
  '\v': "\\v",
}

// Makes all characters in the line visible, and marks the end with a '$'.
// Splits long lines, where the first one starts at the given column.
escape-line_ line/string --column/int -> string:
  result := io.Buffer
  line.to-byte-array.do: | byte/int |
    if column >= ESCAPED-WIDTH_:
      result.write "\\\n"
      column = 0
    escaped := ESCAPES_.get byte
    if escaped:
      result.write escaped
      column += 2
    else if ' ' <= byte <= '~':
      result.write-byte byte
      column++
    else:
      result.write "\\$(byte >> 6)$((byte >> 3) & 7)$(byte & 7)"
      column += 4
  result.write "\$"
  return result.bytes.to-string

ESCAPED-WIDTH_ ::= 76

// Whether the part of an 's' command after the 's' has no regular expression,
// so that the command repeats the last substitution.
is-repeat_ s/string -> bool:
  return s == "" or 'a' <= s[0] <= 'z' or 'A' <= s[0] <= 'Z' or '0' <= s[0] <= '9'

// The replacement in an 's' command can contain newlines.  Reads the rest of the
// lines if necessary, and returns the whole command.
// Outside a command list there is a backslash before each newline.  In a command
// list that backslash has already been removed, since it continues the list.
read-replacement_ command/string input --in-list/bool -> string:
  if is-repeat_ command[1..]: return command
  divider := command[1]
  end := find-regexp-end_ command 2 --divider=divider
  if end == command.size: return command
  if (find-replacement-end_ command (end + 1) --divider=divider) != command.size: return command
  lines := [command]
  while in-list or ends-with-continuation_ lines.last:
    line := input.read-line
    if not line: break
    lines.add line
    if (find-replacement-end_ line 0 --divider=divider) != line.size: break
  return lines.join "\n"

// Reads the text for a command, up to a line with a single dot.
// Returns a string or a Node.
read-text_ input:
  text := NullNode.instance
  while line := input.read-line:
    if line == ".": break
    text = append-line_ text line
  return text

// The line is a string or a MarkedLine.
append-line_ text line:
  return Node.rebalance (Node.append text line) 20

DEFAULT-ADDRESS_ ::= {
  '#': ".",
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
  'W': "1,\$",
  'x': ".",
  'y': ".,.",
  'z': ".+1",
  '=': "\$",
}

class State:
  document/Document
  editor/EditorState_
  current-line/int := ?

  constructor .document .editor:
    current-line = document.current-line

  line-count -> int: return document.line-count

class CommandParser:
  pos := 0
  line/string := ?
  state/State
  // The first problem with a search.  Parsing continues after it, so that the
  // command is known when the error is reported.
  error/string? := null
  // The print suffix after the destination of an 'm' or 't' command.
  print-suffix/string := ""

  constructor line/string .state:
    if line.size > 0 and is-command-char_ line[0]:
      this.line = (DEFAULT-ADDRESS_.get line[0] --if-absent=: "") + line
    else:
      this.line = line

  parse -> Command:
    to/int? := parse-range-part
    from/int? := to
    if not to and at-separator:
      // The defaults are '1,$' and '.;$'.
      from = char == ';' ? state.current-line + 1 : 1
      pos++
      to = parse-range-part or state.line-count
    // If there are more than two addresses, then the last two are used.
    while to and at-separator:
      check-address to
      // After a semicolon the next address is relative to this one.
      if char == ';' and not error:
        state.current-line = to - 1
        // There is no line 0 to go to.
        if to > 0: state.document.current-line = to - 1
      pos++
      from = to
      to = parse-range-part or from
    return Command.private_ from to line[pos..]

  // In this position '%' means the same as ','.
  at-separator -> bool:
    return char == ',' or char == ';' or char == '%'

  // An invalid address is an error even before the next one is searched for.
  check-address address/int? -> none:
    // The default range is '1,$', even in an empty document.
    if address == 1: return
    if not error and address and not 0 <= address <= state.line-count:
      error = "Invalid address"

  // Parses the address after an 'm' or 't' command, which is the current line if
  // it is left out.  Returns null if it is invalid.  Also sets $print-suffix.
  parse-destination address/string -> int?:
    parser := CommandParser "" state
    parser.line = address
    result := parser.parse-range-part or state.current-line + 1
    error = parser.error
    suffix := parse-print-suffix_ address[parser.pos..]
    if not suffix: return null
    print-suffix = suffix
    return result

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

  skip-blanks -> none:
    while char == ' ' or char == '\t': pos++

  // Parses any number of offsets, like '+1--'.  A number without a sign is added.
  // Also skips the blanks after the address.
  parse-offsets -> int:
    result := 0
    while true:
      skip-blanks
      if on-digit:
        result += parse-int
      else if consume '+':
        result += on-digit ? parse-int : 1
      else if consume '-':
        result -= on-digit ? parse-int : 1
      else:
        return result

  // Parses a regular expression between slashes or question marks, and returns
  // the 1-based number of the line it finds.  If there is an error it is recorded,
  // and the result is an arbitrary line number.
  parse-search -> int:
    divider := char
    end := find-regexp-end_ line (pos + 1) --divider=divider
    re := line[pos + 1 .. end]
    // The final delimiter can be left out at the end of the line.
    pos = min line.size (end + 1)
    case-sensitive := not (consume 'I')
    if error: return 1
    compiled := state.editor.compile re --case-sensitive=case-sensitive: | message |
      error = message
      return 1
    found := state.document.search compiled --backwards=(divider == '?') state.current-line
    if found: return found + 1
    error = "No match"
    return 1

  // Parses the name of a mark, and returns the 1-based number of the line that has
  // it.  If there is an error it is recorded, and the result is an arbitrary
  // line number.
  parse-mark -> int:
    start := pos
    name := char
    if name: pos++
    if error: return 1
    mark := mark-bit_ name
    if not mark:
      error = "Invalid mark: '$line[start..]'"
      return 1
    found := Node.find-mark state.document.root mark
    if found: return found + 1
    error = "No line has the mark '$(%c name)'"
    return 1

  // Parses the range part and returns the 1-based literal line number.
  parse-range-part -> int?:
    skip-blanks
    base/int := ?
    if on-digit:
      base = parse-int
    else if consume '$':
      base = state.line-count
    else if consume '.':
      base = state.current-line + 1  // Add 1 because current-line is 0-based.
    else if char == '/' or char == '?':
      base = parse-search
    else if consume '\'':
      base = parse-mark
    else:
      if char == '+' or char == '-':
        base = state.current-line + 1
      else:
        return null
    return base + parse-offsets

class Command:
  from/int?
  to/int?
  command/string

  constructor.private_ f/int? .to .command:
    from = f ? f - 1 : null

nth-match_ re/regexp.RegExp line/string n/int -> regexp.Match?:
  counter := 1
  re.all-matches line 0: | match/regexp.Match |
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
  end := find-regexp-end_ s i --divider=divider
  if end == s.size:
    on-error.call "No closing delimiter"
    unreachable
  return end

// Returns the position of the delimiter that ends the regular expression that
// starts at position $i, or the size of the string if there is none.
find-regexp-end_ s/string i/int --divider/int -> int:
  while i < s.size:
    if s[i] == divider: return i
    if s[i] == '\\':
      i += 2
    else if s[i] == '[':
      i = find-bracket-end_ s i
    else:
      i++
  return s.size

// Returns the position of the delimiter that ends the replacement that starts at
// position $i, or the size of the string if there is none.
find-replacement-end_ s/string i/int --divider/int -> int:
  while i < s.size:
    if s[i] == divider: return i
    i += s[i] == '\\' ? 2 : 1
  return s.size

// Returns the position after the bracket expression that starts at position $i.
// Delimiters and backslashes are ordinary characters in there.
find-bracket-end_ s/string i/int -> int:
  i++
  if i < s.size and s[i] == '^': i++
  if i < s.size and s[i] == ']': i++
  while i < s.size:
    if s[i] == ']': return i + 1
    if s[i] == '[' and i + 1 < s.size and (s[i + 1] == ':' or s[i + 1] == '.' or s[i + 1] == '='):
      // A class like [:alpha:].
      end := s.index-of "$(%c s[i + 1])]" (i + 2)
      i = end < 0 ? s.size : end + 2
    else:
      i++
  return s.size

compile-regexp_ re/string --case-sensitive/bool [on-error] -> regexp.RegExp:
  exception := catch:
    return regexp.RegExp.sed re --case-sensitive=case-sensitive
  on-error.call "Invalid regular expression: $exception"
  unreachable

/// A regular expression for searching one or more lines.
class LineRegExp extends LineMatcher:
  re/regexp.RegExp
  can-search-text/bool
  // The same regular expression, for searching a text with several lines.  Only
  // compiled if it is needed.
  text-re_/regexp.RegExp? := null

  constructor .re:
    can-search-text = stays-on-line_ re.pattern

  matches line/string -> bool: return re.has-matching line

  next-match text/string from/int -> int?:
    if not text-re_:
      // With this flag '^' and '$' match at newlines, and '.' and '[^a]' don't
      // match them.
      text-re_ = regexp.RegExp.sed re.pattern --multiline --case-sensitive=re.case-sensitive
    text-re_.all-matches text from: | match/regexp.Match |
      return match.index
    return null

  // Whether we can be sure that the regular expression finds the same lines in a
  // text with several lines as in the separate lines.  This is not the case if a
  // part of it can match a newline, like '\s', or looks for the ends of the text.
  static stays-on-line_ pattern/string -> bool:
    // Classes like [:space:].
    if pattern.contains "[:" or pattern.contains "[." or pattern.contains "[=": return false
    i := 0
    while i < pattern.size:
      c := pattern.at --raw i++
      if c < ' ': return false
      if c == '\\':
        if i == pattern.size: return false
        if (SAFE-ESCAPES_.index-of (pattern.at --raw i++)) < 0: return false
    return true

  static SAFE-ESCAPES_ ::= "(){}|+?.*[]^\$/\\123456789wbB<>-".to-byte-array

/// Accepts the lines that the regular expression doesn't match.
class InvertedMatcher_ extends LineMatcher:
  re/LineRegExp
  constructor .re:
  matches line/string -> bool: return not re.matches line

/**
Accepts all lines that the regular expression matches, and perhaps others.
For when the caller looks for the matches in the line anyway, so that it would be
  a waste of time to search it twice.
*/
class CandidateMatcher_ extends LineMatcher:
  re/LineRegExp
  constructor .re:
  matches line/string -> bool: return true
  can-search-text -> bool: return re.can-search-text
  next-match text/string from/int -> int?: return re.next-match text from

class Substitution:
  re/LineRegExp
  replacement/string
  replacer_/Replacer_
  // Whether to replace all matches, or just the one given by $match-number.
  global/bool
  match-number/int
  print-suffix/string

  constructor .re .replacement --.global --.match-number --.print-suffix:
    // The string can only be parsed when the number of captures is known.
    replacer_ = Replacer_ replacement re.re.number-of-captures

  // Whether lines are split.
  is-multi-line -> bool: return replacement.contains "\n"

  // For lines without marks, which is nearly all of them.  Never modified.
  static NO-POSITIONS_ ::= {:}

  // The line is a string or a MarkedLine.
  // Returns the new line, or a Node if it was split into several lines.
  // Returns null if there was no match.
  apply line:
    text/string := line is MarkedLine ? line.text : line
    // The marks stay with their text.
    old-positions/Map := line is MarkedLine ? line.positions : NO-POSITIONS_
    positions := old-positions.is-empty ? old-positions : old-positions.copy
    growth := 0  // From the replacements so far.
    result := apply_ text: | match/regexp.Match replacement/string |
      old-positions.do: | mark position |
        if position >= match.end-index:
          positions[mark] += replacement.size - (match.end-index - match.index)
        else if position >= match.index:
          positions[mark] = match.index + growth + (replacer_.new-position match position)
      growth += replacement.size - (match.end-index - match.index)
    if not result: return null
    if not is-multi-line: return MarkedLine.create result positions

    lines := NullNode.instance
    start := 0
    result.split "\n": | part/string |
      end := start + part.size
      in-part := {:}
      positions.do: | mark position |
        if start <= position <= end: in-part[mark] = position - start
      lines = append-line_ lines (MarkedLine.create part in-part)
      start = end + 1
    return lines

  // Calls the block with each match and its replacement, from left to right.
  apply_ line/string [block] -> string?:
    if not global:
      match/regexp.Match? := nth-match_ re.re line match-number
      if not match: return null
      new-text := replacer_.text match
      block.call match new-text
      return line[..match.index] + new-text + line[match.end-index..]
    matched := false
    result := re.re.replace line --all: | match/regexp.Match |
      matched = true
      new-text := replacer_.text match
      block.call match new-text
      new-text
    return matched ? result : null

// Parses the part of a substitute command that comes after the 's'.
parse-substitute s/string --editor/EditorState_ [on-error] -> Substitution:
  if is-repeat_ s: return parse-repeat_ s --editor=editor on-error
  divider := s[0]
  if divider >= 'A' or divider == ' ':
    on-error.call "Invalid regexp delimiter"
    unreachable
  i := get-regexp-end s 1 --divider=divider on-error
  end := find-replacement-end_ s (i + 1) --divider=divider
  if end == s.size and ends-with-continuation_ s:
    on-error.call "Ends with backslash"
    unreachable
  replacement := s[i + 1..end]
  flags := end == s.size ? "" : s[end + 1..]
  case-sensitive := not (parse-flag_ "i" flags: flags = it)
  if case-sensitive: case-sensitive = not (parse-flag_ "I" flags: flags = it)

  parsed := editor.compile s[1..i] --case-sensitive=case-sensitive on-error

  global := parse-flag_ "g" flags: flags = it
  match-number := 1
  if not global: match-number = parse-number-flag_ flags: flags = it
  print-suffix := parse-print-suffix_ flags
  if not print-suffix:
    on-error.call "Invalid flags: '$flags'"
    unreachable
  return Substitution parsed replacement --global=global --match-number=match-number --print-suffix=print-suffix

// Parses the flags of an 's' command that repeats the last substitution.  They
// are added to the ones it had.
parse-repeat_ flags/string --editor/EditorState_ [on-error] -> Substitution:
  last := editor.last-substitution
  if not last:
    on-error.call "No previous substitution"
    unreachable
  if flags == "": return last
  re := (parse-flag_ "r" flags: flags = it) ? editor.last-regexp : last.re
  global := last.global
  match-number := last.match-number
  if (parse-flag_ "g" flags: flags = it):
    global = true
  else:
    without-number := flags
    number := parse-number-flag_ flags: without-number = it
    if without-number != flags:
      flags = without-number
      global = false
      match-number = number
  print-suffix := parse-print-suffix_ flags
  if not print-suffix:
    on-error.call "Invalid flags: '$flags'"
    unreachable
  if print-suffix == "": print-suffix = last.print-suffix
  return Substitution re last.replacement --global=global --match-number=match-number --print-suffix=print-suffix

// The replacement string of an 's' command.
// In the string, '&' is the matched text, '\\1' is the first group, and a
// backslash before any other character makes it literal.
class Replacer_:
  // Strings are literal text, and integers are groups.  Group 0 is the match.
  parts_/List
  // The replacement if it doesn't depend on the match.
  literal_/string?

  constructor replacement/string number-of-captures/int:
    parts_ = parse_ replacement number-of-captures
    literal_ = (parts_.any: it is int) ? null : (parts_.join "")

  text match/regexp.Match -> string:
    if literal_: return literal_
    return (parts_.map: part-text_ it match).join ""

  /**
  Finds the place where a character of the match is in the replacement.
  The $position is relative to the start of the line, and the result is relative
    to the start of the replacement.
  If the character is not copied to the replacement, returns 0.
  */
  new-position match/regexp.Match position/int -> int:
    result := 0
    parts_.do: | part |
      if part is int:
        start := match.index part
        if start and start <= position < (match.end-index part):
          return result + position - start
      result += (part-text_ part match).size
    return 0

  static part-text_ part match/regexp.Match -> string:
    if part is string: return part
    // A group that didn't take part in the match is replaced with nothing.
    return match[part] or ""

  static parse_ repl/string number-of-captures/int -> List:
    parts := []
    start := 0  // Of the literal text that has not been added yet.
    i := 0
    while i < repl.size:
      if repl[i] == '&':
        parts.add repl[start..i]
        parts.add 0
        i++
        start = i
      else if repl[i] == '\\':
        parts.add repl[start..i]
        i++
        j := i
        while j < repl.size and '0' <= repl[j] <= '9' and j - i < 10: j++
        group := j == i ? 0 : int.parse repl[i..j]
        if 0 < group <= number-of-captures:
          parts.add group
          i = j
          start = i
        else:
          // The character after the backslash is literal.
          start = i
          i++
      else:
        i++
    parts.add repl[start..]
    return parts
