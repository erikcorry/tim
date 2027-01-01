import io

/*
class IterationPoint:
  // The line number.
  line-number /int
  // Whether the iteration point is the string on the left or the right.
  is-left /bool
  // The current node.
  node /Node
  // For left iteration points, this is the parent node.  For right iterations
  // points it may be a higher parent, one that is a parent of the successor.
  parent /IterationPoint?

  constructor .is-left .node .parent:

  line -> string:
    if is-left: return node.left
    return node.right

  next -> IterationPoint:
    if is-left:
      if node.right is string:
        return IterationPoint (line + 1) false node parent
      // Node.right is a node.  We need to move to the left-most child of it.
      grnd-prnt := parent
      prnt := this
      nd := node.right
      while true:
        if n.left is string:
          return IterationPoint (line + 1) false n parent
        prnt = IterationPoint 0 true n prnt
*/

/// Something that lines are compared with, normally a regular expression.
abstract class LineMatcher:
  abstract matches line/string -> bool

  /**
  Text that is in every line that matches, or null if that is not known.
  Most lines can be skipped without making a string for each of them.
  */
  required-text -> RequiredText?: return null

/**
A piece of text to look for in many lines at once, as a fast way to find the
  lines that are worth a closer look.
*/
class RequiredText:
  // If the case is ignored, then the ASCII letters are in lower case.
  bytes_/ByteArray
  ignore-case_/bool
  // The index of the byte that is searched for first.  The rest are only
  // compared where it is found, so it should be a rare one.
  anchor_/int

  // Common characters in text, starting with the most common one.
  static COMMON_ ::= " etaoinsrhldcumfpgwybvkxjqz".to-byte-array

  /// If $ignore-case is true, then the ASCII letters in the $text must be in lower
  ///   case, and match both cases.
  constructor text/string --ignore-case/bool:
    bytes_ = text.to-byte-array
    ignore-case_ = ignore-case
    anchor := 0
    best := -1
    bytes_.size.repeat:
      rarity := COMMON_.index-of bytes_[it]
      if rarity < 0: rarity = COMMON_.size
      if rarity > best:
        best = rarity
        anchor = it
    anchor_ = anchor

  /**
  Calls the $block with a position in each line of $lines that has the text.
  The block must return the position where the search continues, which is normally
    the start of the next line.  It can be after the end of the $lines.
  */
  do lines/ByteArray [block] -> none:
    lower := bytes_[anchor_]
    upper := (ignore-case_ and 'a' <= lower <= 'z') ? lower - 'a' + 'A' : null
    // The next positions of the two.  They are only searched for again when we
    // have passed them, since one of them can be far away.
    next-lower := find_ lines lower 0
    next-upper := upper ? (find_ lines upper 0) : lines.size
    while true:
      position := min next-lower next-upper
      if position == lines.size: return
      from := position + 1
      if matches-at_ lines (position - anchor_): from = min lines.size (block.call position)
      if next-lower < from: next-lower = find_ lines lower from
      if next-upper < from: next-upper = find_ lines upper from

  // Returns the size if the byte is not found.
  static find_ lines/ByteArray byte/int from/int -> int:
    if from >= lines.size: return lines.size
    result := lines.index-of byte --from=from
    return result < 0 ? lines.size : result

  matches-at_ lines/ByteArray position/int -> bool:
    if position < 0 or position + bytes_.size > lines.size: return false
    bytes_.size.repeat:
      byte := lines[position + it]
      if ignore-case_ and 'A' <= byte <= 'Z': byte += 'a' - 'A'
      if byte != bytes_[it]: return false
    return true

abstract class Node:
  abstract line-count -> int

  abstract do [block] -> none

  abstract dump_ -> string

  abstract dump_ p1/string p2/string p3/string p4/string p5/string -> string

  abstract range from/int to/int -> Node

  /**
   * Creates a tree that has the numbered lines in it.
   * $root a string, or a Node, including NullNode.
   * zero-based $from, $to.  To is non-inclusive.
   */
  static range root from/int to/int:
    if from >= to: return NullNode.instance
    if root is string:
      if from != 0 or to != 1: throw "Invalid range $from-$to"
      return root
    return root.range from to

  /**
  Replaces the lines from $from to $to with $lines, which is a string or a Node.
  Zero-based $from, $to.  $to is non-inclusive.

  The new lines are put in the place of the old ones, deep in the tree.  Thus,
    unlike when a tree is built from the part before, the new lines, and the
    part after, the tree doesn't get deeper with each replacement.
  */
  static replace root from/int to/int lines:
    count := line-count root
    if not 0 <= from <= to <= count: throw "Invalid range $from-$to"
    if from == 0 and to == count: return lines
    if is-line_ root:
      // Nothing is replaced, so this is an insertion.
      return from == 0 ? (append lines root) : (append root lines)
    if root is Unvisited:
      child := root.child
      if is-line_ child:
        return from == 0 ? (append lines root) : (append root lines)
      return replace_ (Unvisited.wrap child.left) (Unvisited.wrap child.right) from to lines
    return replace_ root.left root.right from to lines

  static replace_ left right from/int to/int lines:
    left-count := line-count left
    if to <= left-count:
      return append (replace left from to lines) right
    if from >= left-count:
      return append left (replace right (from - left-count) (to - left-count) lines)
    return append
        replace left from left-count lines
        range right (to - left-count) (line-count right)

  /**
  Calls the $block for each line that the $matcher accepts.
  The arguments are the line number, the line, and the line as it is in the tree,
    which is a $MarkedLine if it has marks.
  The first line of the $root has the number $at.
  */
  static do-matching root matcher/LineMatcher at/int [block] -> none:
    if root is string:
      if matcher.matches root: block.call at root root
    else if root is MarkedLine:
      if matcher.matches root.text: block.call at root.text root
    else if root is Unvisited:
      do-matching root.child matcher at block
    else if root is LinesNode and not root.is-split:
      root.do-matching_ matcher at block
    else if root is not NullNode:
      do-matching root.left matcher at block
      do-matching root.right matcher (at + (line-count root.left)) block

  /// Like $do-matching, but starts with the last line.
  static do-matching-reversed root matcher/LineMatcher at/int [block] -> none:
    if root is Unvisited:
      do-matching-reversed root.child matcher at block
    else if root is LinesNode and not root.is-split:
      numbers := []
      lines := []
      root.do-matching_ matcher at: | line-number line |
        numbers.add line-number
        lines.add line
      for i := lines.size - 1; i >= 0; i--: block.call numbers[i] lines[i] lines[i]
    else if root is BinaryNode or root is LinesNode:
      do-matching-reversed root.right matcher (at + (line-count root.left)) block
      do-matching-reversed root.left matcher at block
    else:
      do-matching root matcher at block

  /**
  Replaces each line that the $matcher accepts with the result of calling the
    $block on it.
  The block is called with the same arguments as for $do-matching.  The line
    numbers are the ones before the substitution.
  The block can return a string, or a Node with any number of lines, including
    NullNode, which removes the line.  If it returns null the line is unchanged.
    It is up to the block to keep the marks.
  */
  static substitute root matcher/LineMatcher at/int [block]:
    return substitute_ root matcher at --unvisited=false block

  // If the lines are $unvisited, then the lines that don't change are wrapped in
  // $Unvisited nodes.
  static substitute_ root matcher/LineMatcher at/int --unvisited/bool [block]:
    if root is Unvisited:
      new-child := substitute_ root.child matcher at --unvisited block
      // Keep the whole node if nothing changed.
      return (new-child is Unvisited and (identical new-child.child root.child)) ? root : new-child
    if root is BinaryNode or (root is LinesNode and root.is-split):
      left := root.left
      right := root.right
      new-left := substitute_ left matcher at --unvisited=unvisited block
      new-right := substitute_ right matcher (at + (line-count left)) --unvisited=unvisited block
      if unvisited:
        if new-left is Unvisited and new-right is Unvisited:
          if (identical new-left.child left) and (identical new-right.child right): return Unvisited.wrap root
      else if (identical new-left left) and (identical new-right right):
        return root
      return append new-left new-right
    // The lines have to be changed in order, and only once, so collect the
    // changes before building the new tree.
    numbers := []
    replacements := []
    do-matching root matcher at: | line-number line leaf |
      replacement := block.call line-number line leaf
      if replacement != null:
        numbers.add line-number - at
        replacements.add replacement
    return replace-lines_ root 0 numbers replacements 0 numbers.size --unvisited=unvisited

  // Uses the replacements with indexes from $from to $to, which are for the lines
  // with the given $numbers.  The $root starts with the line number $at.
  static replace-lines_ root at/int numbers/List replacements/List from/int to/int --unvisited/bool:
    if from == to: return unvisited ? (Unvisited.wrap root) : root
    if is-line_ root: return replacements[from]
    middle := at + (line-count root.left)
    split := from
    while split < to and numbers[split] < middle: split++
    return append
        replace-lines_ root.left at numbers replacements from split --unvisited=unvisited
        replace-lines_ root.right middle numbers replacements split to --unvisited=unvisited

  /**
  Finds the first unvisited line that the $matcher accepts.
  Calls $found with the zero-based line number, if there is such a line.
  Returns a tree where that line, and the ones before it, are not in an
    $Unvisited node any more.  The shape of the tree doesn't change.
  The first line of the $root has the number $at.
  */
  static visit root at/int matcher/LineMatcher [found]:
    if root is Unvisited:
      do-matching root.child matcher at: | line-number |
        found.call line-number
        return Unvisited.wrap-after root.child (line-number - at + 1)
      return root.child
    if not has-unvisited root: return root
    done := false
    left := visit root.left at matcher: | line-number |
      done = true
      found.call line-number
    right := done
        ? root.right
        : visit root.right (at + (line-count root.left)) matcher found
    return BinaryNode left right

  /// Whether there is an $Unvisited node in the tree.
  static has-unvisited root -> bool:
    return root is Unvisited or (root is BinaryNode and root.has-unvisited_)

  /// Returns the tree without the $Unvisited nodes.
  static remove-unvisited root:
    if root is Unvisited: return root.child
    if not has-unvisited root: return root
    return BinaryNode (remove-unvisited root.left) (remove-unvisited root.right)

  /// Whether the $root is a single line, that can't be split further.
  static is-line_ root -> bool:
    return root is string or root is MarkedLine

  static do_ root [block] -> none:
    if root is string:
      block.call root
    else:
      root.do block

  /// The bitmap of the marks that are on lines in the tree.
  static marks root -> int:
    if root is string: return 0
    return root.marks

  /**
  Returns the zero-based number of the line that has the $mark, or null if there
    is none.
  The $mark is a bitmap with a single bit.
  */
  static find-mark root mark/int -> int?:
    if (marks root) & mark == 0: return null
    line-number := 0
    while true:
      if root is Unvisited: root = root.child
      if root is MarkedLine: return line-number
      if (marks root.left) & mark != 0:
        root = root.left
      else:
        line-number += line-count root.left
        root = root.right

  /**
  Returns a tree where the zero-based line $at has the $mark at its start, and no
    other line has it.
  */
  static set-mark root at/int mark/int:
    return add-mark_ (remove-marks root mark) at mark

  static add-mark_ root at/int mark/int:
    if root is string: return MarkedLine root {mark: 0}
    if root is MarkedLine:
      positions/Map := root.positions.copy
      positions[mark] = 0
      return MarkedLine root.text positions
    if root is Unvisited: return Unvisited.wrap (add-mark_ root.child at mark)
    left-count := line-count root.left
    if at < left-count: return BinaryNode (add-mark_ root.left at mark) root.right
    return BinaryNode root.left (add-mark_ root.right (at - left-count) mark)

  /**
  Returns the tree without the marks that are in the bitmap $unwanted.
  Only rebuilds the parts of the tree that have them.
  */
  static remove-marks root unwanted/int:
    if (marks root) & unwanted == 0: return root
    if root is MarkedLine:
      return MarkedLine.create root.text (root.positions.filter: | mark _ | mark & unwanted == 0)
    if root is Unvisited: return Unvisited.wrap (remove-marks root.child unwanted)
    return BinaryNode (remove-marks root.left unwanted) (remove-marks root.right unwanted)

  /**
  Returns the $lines with the marks of the $old lines that they replace.
  Each mark goes to the start of the line in the same place, or the last one if
    there are not enough lines.
  */
  static inherit-marks old lines:
    count := line-count lines
    remaining := marks old
    if count == 0: return lines
    while remaining != 0:
      mark := remaining & -remaining
      remaining ^= mark
      lines = set-mark lines (min (find-mark old mark) (count - 1)) mark
    return lines

  /// Joins the lines to a single line, where the marks are on the same text.
  static join root:
    parts := []
    positions := {:}
    size := 0
    do-leaves_ root: | leaf |
      text/string := leaf is MarkedLine ? leaf.text : leaf
      if leaf is MarkedLine:
        leaf.positions.do: | mark position | positions[mark] = size + position
      parts.add text
      size += text.size
    return MarkedLine.create (parts.join "") positions

  static do-leaves_ root [block] -> none:
    if is-line_ root:
      block.call root
    else if root is Unvisited:
      do-leaves_ root.child block
    else if root is LinesNode:
      root.do block
    else if root is BinaryNode:
      do-leaves_ root.left block
      do-leaves_ root.right block

  /// Writes the lines to the $buffer, with a newline after each one.
  static write root buffer/io.Buffer -> none:
    if root is LinesNode and not root.is-split:
      buffer.write root.bytes_
      buffer.write-byte '\n'
    else if root is Unvisited:
      write root.child buffer
    else if is-line_ root:
      buffer.write (root is string ? root : root.text)
      buffer.write-byte '\n'
    else if root is not NullNode:
      write root.left buffer
      write root.right buffer

  static append root lines:
    if root is NullNode: return lines
    if lines is NullNode: return root
    return BinaryNode root lines

  static prepend root lines:
    if root is NullNode: return lines
    if lines is NullNode: return root
    return BinaryNode lines root

  static rebalance root limit/int:
    if root is string: return root
    return root.rebalance limit

  /**
  Rebalances repeatedly while the tree is much deeper than it needs to be.
  Does nothing if the depth is reasonable, so that this can be called often.
  */
  static limit-depth root:
    if root is not BinaryNode: return root
    minimum := 64 - root.line-count.count-leading-zeros
    limit := max 20 (minimum * 2)
    MAX-REBALANCES_.repeat:
      if root is not BinaryNode or root.depth <= limit: return root
      root = root.rebalance limit
    return root

  // Rebalancing is not guaranteed to reach the wanted depth.
  static MAX-REBALANCES_ ::= 100

  static line-count node -> int:
    if node is string: return 1
    return node.line-count

class NullNode extends Node:
  line-count -> int: return 0
  depth -> int: return 0
  marks -> int: return 0

  stringify -> string: return "(nullnode)"

  static instance := NullNode

  do [block] -> none:
    // Do nothing.

  dump_ -> string:
    return ""

  dump_ p1/string p2/string p3/string p4/string p5/string -> string:
    return ""

  range from/int to/int -> Node:
    if from != 0 or to != 0: throw "Invalid range"
    return this

  rebalance limit/int -> Node:
    return this

  rebalance_ limit/int --force-single-answer/bool -> List:
    return [NullNode.instance, this, NullNode.instance]

/**
Several consecutive lines that are stored as a single piece of text.

Most of a big file is never changed, and storing it like this takes much less
  time and memory than a node for each line.

When a part of the lines is needed the node is split in two, and the halves are
  split further if necessary.  This changes the node, but the nodes that use it
  can't tell the difference: It still has the same lines, and the same count and
  depth, which they have cached.  Thus, it counts as immutable, and all versions
  of the document that share the node also share the work of splitting it.

It is always split near the middle, so editing the lines one by one makes a tree
  with a reasonable depth.
*/
class LinesNode extends Node:
  // The lines, with newlines between them, but not after the last one.  Null if
  // the node has been split.
  bytes_/ByteArray? := ?
  // Strings or LinesNodes, or null if the node has not been split.
  left_ := null
  right_ := null
  line-count/int

  /**
  Returns a string if there is only one line.
  There are newlines between the lines, but not after the last one, so the last
    line is empty if the $bytes end with a newline.
  The $bytes must be valid UTF-8, and must not be modified later.
  */
  static create bytes/ByteArray:
    return create_ bytes (count-lines_ bytes)

  static create_ bytes/ByteArray line-count/int:
    return line-count == 1 ? bytes.to-string : (LinesNode.private_ bytes line-count)

  constructor.private_ .bytes_ .line-count:

  static count-lines_ bytes/ByteArray -> int:
    count := 1
    position := bytes.index-of '\n'
    while position >= 0:
      count++
      position = bytes.index-of '\n' --from=position + 1
    return count

  marks -> int: return 0

  // Rebalancing treats this node as a leaf.  This can't depend on whether the node
  // has been split.
  depth -> int: return 1

  rebalance limit/int -> Node: return this

  is-split -> bool: return bytes_ == null

  left:
    split_
    return left_

  right:
    split_
    return right_

  split_ -> none:
    if is-split: return
    bytes := bytes_
    // There is at least one newline.  Use the one nearest to the middle.
    after := bytes.size / 2
    before := after - 1
    newline/int := ?
    while true:
      if after < bytes.size:
        if bytes[after] == '\n':
          newline = after
          break
        after++
      if before >= 0:
        if bytes[before] == '\n':
          newline = before
          break
        before--
    left-bytes := bytes[..newline]
    left-count := count-lines_ left-bytes
    left_ = create_ left-bytes left-count
    right_ = create_ bytes[newline + 1..] (line-count - left-count)
    bytes_ = null

  do [block] -> none:
    if is-split:
      Node.do_ left_ block
      Node.do_ right_ block
      return
    // Another command could split the node while we are using it.
    bytes := bytes_
    start := 0
    while true:
      newline := bytes.index-of '\n' --from=start
      if newline < 0: break
      block.call bytes[start..newline].to-string
      start = newline + 1
    block.call bytes[start..].to-string

  // Like $Node.do-matching, for a node that is not split.
  do-matching_ matcher/LineMatcher at/int [block] -> none:
    required := matcher.required-text
    if required:
      bytes := bytes_
      start := 0  // Of a line.
      required.do bytes: | position/int |
        end := bytes.index-of '\n' --from=start
        while 0 <= end < position:
          at++
          start = end + 1
          end = bytes.index-of '\n' --from=start
        if end < 0: end = bytes.size
        line := bytes[start..end].to-string
        if matcher.matches line: block.call at line line
        // Continue with the next line.  If this is the last one, then there is
        // nothing left to search.
        at++
        start = end + 1
        start
      return
    do: | line/string |
      if matcher.matches line: block.call at line line
      at++

  line n/int -> string:
    if not 0 <= n < line-count: throw "Invalid line"
    if is-split:
      left-count := Node.line-count left_
      half := n < left-count ? left_ : right_
      if half is string: return half
      return half.line (n < left-count ? n : n - left-count)
    bytes := bytes_
    start := 0
    n.repeat: start = (bytes.index-of '\n' --from=start) + 1
    end := bytes.index-of '\n' --from=start
    return bytes[start..(end < 0 ? bytes.size : end)].to-string

  range from/int to/int:
    if from == 0 and to == line-count: return this
    left-count := Node.line-count left
    if to <= left-count: return Node.range left from to
    if from >= left-count: return Node.range right (from - left-count) (to - left-count)
    return BinaryNode
        Node.range left from left-count
        Node.range right 0 (to - left-count)

  dump_ -> string:
    return dump_ "" "" "" "" ""

  dump_ p1/string p2/string parent-connector/string p4/string p5/string -> string:
    if is-split: return (BinaryNode left_ right_).dump_ p1 p2 parent-connector p4 p5
    return "$parent-connector($line-count lines)\n"

/**
A line that has one or more marks.

There is at most one line in a document with a given mark.  Lines keep their
  marks when they are moved, but the marks must be removed from a copy of lines
  that are still in the document.  See $Node.remove-marks.

A mark has a position in the line, so that it stays with the same text when the
  line is edited, joined or split.
*/
class MarkedLine extends Node:
  text/string
  // A bitmap, which is never 0.
  marks/int
  // Maps from each mark, as a bitmap with a single bit, to the index in the text.
  // An index can be at the end of the text.  The map is never modified.
  positions/Map

  constructor .text .positions:
    bits := 0
    positions.do --keys: bits |= it
    marks = bits

  /// Returns a plain string if there are no marks.
  static create text/string positions/Map:
    return positions.is-empty ? text : (MarkedLine text positions)

  line-count -> int: return 1
  depth -> int: return 1

  rebalance limit/int -> Node: return this

  do [block] -> none: block.call text

  line n/int -> string:
    if n != 0: throw "Invalid line"
    return text

  range from/int to/int -> Node:
    if from != 0 or to != 1: throw "Invalid range"
    return this

  dump_ -> string:
    return dump_ "" "" "" "" ""

  dump_ p1/string p2/string parent-connector/string p4/string p5/string -> string:
    names := ""
    positions.do: | mark position |
      names += "'$(%c 'a' + mark.count-trailing-zeros)$(position == 0 ? "" : "+$position")"
    return "$parent-connector($names)$text\n"

/**
A part of the tree with lines that a 'g' command has not reached yet.

Splitting it with $range gives smaller unvisited parts, but the lines in it
  can only be replaced with ordinary lines.  Thus, lines that are changed or
  deleted before they are reached are not visited.
An $Unvisited node never contains other $Unvisited nodes.
*/
class Unvisited extends Node:
  // A string or a Node, but never a NullNode.
  child := ?

  constructor.private_ .child:

  static wrap root:
    if root is NullNode: return root
    return Unvisited.private_ root

  /// Wraps the lines after the first $count lines.
  static wrap-after root count/int:
    if count == 0: return wrap root
    if count == (Node.line-count root): return root
    left-count := Node.line-count root.left
    return BinaryNode
        wrap-after root.left (min count left-count)
        wrap-after root.right (max 0 (count - left-count))

  line-count -> int: return Node.line-count child
  marks -> int: return Node.marks child

  // Rebalancing treats this node as a leaf.
  depth -> int: return 1

  rebalance limit/int -> Node: return this

  do [block] -> none:
    if child is string:
      block.call child
    else:
      child.do block

  line n/int -> string:
    if child is not string: return child.line n
    if n != 0: throw "Invalid line"
    return child

  range from/int to/int -> Node:
    if from == 0 and to == line-count: return this
    return wrap (Node.range child from to)

  dump_ -> string:
    return dump_ "" "" "" "" ""

  dump_ p1/string p2/string parent-connector/string p4/string p5/string -> string:
    return "$parent-connector($line-count unvisited)\n"

class BinaryNode extends Node:
  left := ?
  right := ?
  line-count /int := ?
  depth /int := ?
  has-unvisited_ /bool := ?
  // A bitmap of the marks on the lines below this node.
  marks /int := ?

  constructor .left .right:
    marks = (Node.marks left) | (Node.marks right)
    has-unvisited_ = (Node.has-unvisited left) or (Node.has-unvisited right)
    line-count = (left is string ? 1 : left.line-count)
        + (right is string ? 1 : right.line-count)
    depth = 1 + (max (left is string ? 1 : left.depth)
                     (right is string ? 1 : right.depth))

  do [block] -> none:
    if left is string:
      block.call left
    else:
      left.do block
    if right is string:
      block.call right
    else:
      right.do block

  dump_ -> string:
    return dump_ "" "" "" "" ""

  static VERTICAL-BAR ::= "\u{2502}"
  static TOP-CURVE ::= "\u{256D}"
  static BOTTOM-CURVE ::= "\u{2570}"
  static T-SHAPE ::= "\u{2524}"

  dump_ top-prefix above-prefix/string parent-connector/string below-prefix/string bottom-prefix/string -> string:
    result := ""
    // 0 = top does connector
    // 1 = bottom does connector
    // 2 = we do connector.
    connector-type := ?
    if left is not string and left is not NullNode:
      connector-type = 0
    else if right is not string and right is not NullNode:
      connector-type = 1
    else:
      connector-type = 2
    if left is string or left is NullNode:
      result += top-prefix + TOP-CURVE + left.stringify + "\n"
    else:
      result += left.dump_
          top-prefix + " "
          above-prefix + " "
          above-prefix + TOP-CURVE
          above-prefix + VERTICAL-BAR
          connector-type == 0
              ? parent-connector + T-SHAPE
              : above-prefix + VERTICAL-BAR
    if connector-type == 2: result += parent-connector + T-SHAPE + "\n"
    if right is string or right is NullNode:
      result += bottom-prefix + BOTTOM-CURVE + right.stringify + "\n"
    else:
      result += right.dump_
          connector-type == 1
              ? parent-connector + T-SHAPE
              : below-prefix + VERTICAL-BAR
          below-prefix + VERTICAL-BAR
          below-prefix + BOTTOM-CURVE
          below-prefix + " "
          bottom-prefix + " "
    return result

    //  |╭a0
    //  ╰┤ ╭a
    //   │╭┤
    //   ╰┤╰b
    //    ╰c

  /// Rebalance the tree to try to get under a max depth of
  ///   $limit.  Only one rebalancing operation is done, so you
  ///   may need to rerun to get the depth down to the limit.
  ///   If the limit is at least twice the minimum depth of the
  ///   tree it should succeed eventually.
  rebalance limit/int -> Node:
    lcr := rebalance_ (depth - 1) --force-single-answer
    return lcr[1]

  static splat2_ array -> BinaryNode:
    assert: array.size >= 2
    if array.size == 2: return BinaryNode array[0] array[1]
    if array.size == 3: return BinaryNode array[0] (BinaryNode array[1] array[2])
    return BinaryNode
        splat2_ array[.. array.size / 2]
        splat2_ array[array.size / 2 ..]

  /// Return a perfectly rebalanced tree.  Uses a lot of memory if the
  /// tree is very big.
  static splat node/BinaryNode -> BinaryNode:
    max-lines := 1 << node.depth
    if node.line-count * 4 >= max-lines: return node
    array := []
    node.do: array.add it
    return splat2_ array

  rebalance_ limit/int --force-single-answer/bool -> List:
    if left-depth < limit and right-depth < limit: return [NullNode.instance, this, NullNode.instance]

    n1 := null
    n2 := null
    n3 := null
    n4 := null

    if left-depth > right-depth or (left is BinaryNode and right is BinaryNode and left-depth == right-depth and left.line-count < right.line-count):
      lcr := left.rebalance_ (limit - 1) --no-force-single-answer
      n1 = lcr[0]
      n2 = lcr[1]
      n3 = lcr[2]
      n4 = right
    else if right is BinaryNode:
      lcr := right.rebalance_ (limit - 1) --no-force-single-answer
      n1 = left
      n2 = lcr[0]
      n3 = lcr[1]
      n4 = lcr[2]
    else:
      return [NullNode.instance, this, NullNode.instance]
    while n1 is NullNode:
      n1 = n2
      n2 = n3
      n3 = n4
      n4 = NullNode.instance
    while n2 is NullNode and (n3 is not NullNode or n4 is not NullNode):
      n2 = n3
      n3 = n4
      n4 = NullNode.instance
    while n3 is NullNode and n4 is not NullNode:
      n3 = n4
      n4 = NullNode.instance

    n1-depth := (n1 is BinaryNode) ? (n1 as BinaryNode).depth : 1
    n2-depth := (n2 is BinaryNode) ? (n2 as BinaryNode).depth : 1
    n3-depth := (n3 is BinaryNode) ? (n3 as BinaryNode).depth : 1
    n4-depth := (n4 is BinaryNode) ? (n4 as BinaryNode).depth : 1
    if n4 is not NullNode:
      // All 4 are not null.
      if force-single-answer or (n1-depth < limit - 1 and n2-depth < limit - 1 and n3-depth < limit - 1 and n4-depth < limit - 1):
        return [NullNode.instance, BinaryNode (BinaryNode n1 n2) (BinaryNode n3 n4), NullNode.instance]
      else if n3-depth < limit - 1 and n4-depth < limit - 1:
          return [n1, n2, BinaryNode n3 n4]
      else if n1-depth < limit - 1 and n2-depth < limit - 1:
        return [BinaryNode n1 n2, n3, n4]
      else if n2-depth < limit - 1 and n3-depth < limit - 1:
        return [n1, BinaryNode n2 n3, n4]
      if n1-depth + n2-depth < n3-depth + n4-depth:
        return [BinaryNode n1 n2, n3, n4]
      else:
        return [n1, n2, BinaryNode n3 n4]
    if n3 is not NullNode:
      // Three non-null.
      force-left := force-single-answer and (n1-depth <= n3-depth)
      force-right := force-single-answer and not force-left
      if force-left or (n1-depth < limit - 1 and n2-depth < limit - 1 and n3-depth < limit):
        return [NullNode.instance, BinaryNode (BinaryNode n1 n2) n3, NullNode.instance]
      else if force-right or (n1-depth < limit and n2-depth < limit - 1 and n3-depth < limit - 1):
        return [NullNode.instance, BinaryNode n1 (BinaryNode n2 n3), NullNode.instance]
      return [n1, n2, n3]
    if n2 is not NullNode:
      // Two.
      if force-single-answer or (n1-depth < limit - 1 and n2-depth < limit - 1):
        return [NullNode.instance, BinaryNode n1 n2, NullNode.instance]
      return [NullNode.instance, n1, n2]
    return [NullNode.instance, n1, NullNode.instance]

  line n/int -> string:
    if not 0 <= n < line-count: throw "Invalid line"
    if n == 0 and left is string: return left as string
    if n < (Node.line-count left):
      return left.line n
    if n == (Node.line-count left) and right is string: return right as string
    return right.line (n - (Node.line-count left))

  range from/int to/int:
    left-line-count := Node.line-count left
    if from == 0 and to == line-count: return this
    if to <= left-line-count: return left-range from to
    if from >= left-line-count:
      return right-range (from - left-line-count) (to - left-line-count)
    return BinaryNode
        (left-range from left-line-count)
        (right-range 0 (to - left-line-count))

  left-depth -> int:
    if left is string: return 1
    return left.depth

  right-depth -> int:
    if right is string: return 1
    return right.depth

  left-range from/int to/int:
    if left is string:
      if from == 0 and to == 1: return left
      throw "Invalid range"
    return left.range from to

  right-range from/int to/int:
    if right is string:
      if from == 0 and to == 1: return right
      throw "Invalid range"
    return right.range from to

join_ node/Node divider/string -> string:
  array := []
  node.do: array.add it
  return array.join divider
