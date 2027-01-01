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
  Replaces each line with the result of calling the $block on it.
  The block can return a string, or a Node with any number of lines, including
    NullNode, which removes the line.  If it returns null the line is unchanged.
  The second argument to the block is the line as it is in the tree, which is a
    $MarkedLine if it has marks.  It is up to the block to keep them.
  */
  static substitute root [block]:
    if root is string:
      result := block.call root root
      return result == null ? root : result
    return root.substitute block

  /// Calls the $block with each line, starting with the last one.
  static do-reversed root [block] -> none:
    if root is string:
      block.call root
    else if root is Unvisited:
      do-reversed root.child block
    else if root is MarkedLine:
      block.call root.text
    else if root is BinaryNode:
      do-reversed root.right block
      do-reversed root.left block

  /**
  Finds the first unvisited line that the $matches block accepts.
  Calls $found with the zero-based line number, if there is such a line.
  Returns a tree where that line, and the ones before it, are not in an
    $Unvisited node any more.  The shape of the tree doesn't change.
  The first line of the $root has the number $at.
  */
  static visit root at/int [matches] [found]:
    if root is Unvisited:
      index := 0
      root.do: | line/string |
        if matches.call line:
          found.call at + index
          return Unvisited.wrap-after root.child (index + 1)
        index++
      return root.child
    if not has-unvisited root: return root
    done := false
    left := visit root.left at matches: | line-number |
      done = true
      found.call line-number
    right := done
        ? root.right
        : visit root.right (at + (line-count root.left)) matches found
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
    else if root is BinaryNode:
      do-leaves_ root.left block
      do-leaves_ root.right block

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

  substitute [block] -> Node:
    return this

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

  substitute [block]:
    result := block.call text this
    return result == null ? this : result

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

  // Only the lines that the block doesn't change are still unvisited.
  substitute [block]:
    return substitute_ child block

  static substitute_ root [block]:
    if root is string:
      result := block.call root root
      return result == null ? (wrap root) : result
    if root is MarkedLine:
      result := root.substitute block
      return (identical result root) ? (wrap root) : result
    left := substitute_ root.left block
    right := substitute_ root.right block
    if left is Unvisited and right is Unvisited:
      if (identical left.child root.left) and (identical right.child root.right): return wrap root
    return Node.append left right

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

  substitute [block]:
    new-left := Node.substitute left block
    new-right := Node.substitute right block
    if (identical left new-right) and (identical right new-right): return this
    return Node.append new-left new-right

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
