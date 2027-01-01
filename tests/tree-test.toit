import io
import expect show *
import ..bin.tree

main:
  tree-test
  lines-test

tree-test:
  tree/any := NullNode.instance
  expect tree is Node

  tree = Node.append tree "a"
  tree = Node.append tree "b"
  tree = Node.append tree "c"
  tree2/any := Node.append tree "d"

  print
      tree.dump_
  print
      tree2.dump_

  expect-equals "a,b,c" (join tree)
  expect-equals "a,b,c,d" (join tree2)

  expect-equals "a,b,c" (join (Node.range tree 0 3))
  expect-equals "a,b,c" (join (Node.range tree2 0 3))
  expect-equals "b,c,d" (join (Node.range tree2 1 4))

  2.repeat:
    tree = Node.prepend tree "a$it"
    tree = tree.rebalance (tree.depth - 1)

  expect-equals "a1,a0,a,b,c" (join tree)

  2.repeat:
    tree = Node.append tree "b$it"
    tree = tree.rebalance (tree.depth - 1)

  expect-equals "a1,a0,a,b,c,b0,b1" (join tree)

  3.repeat:
    tree = Node.prepend tree "c$it"
    tree = tree.rebalance (tree.depth - 1)

  expect-equals "c2,c1,c0,a1,a0,a,b,c,b0,b1" (join tree)

  3.repeat:
    tree = Node.append tree "d$it"
    tree = tree.rebalance (tree.depth - 1)

  expect-equals "c2,c1,c0,a1,a0,a,b,c,b0,b1,d0,d1,d2" (join tree)

  2.repeat:
    tree = Node.prepend tree "e$it"
    tree = Node.append tree "f$it"
    tree = tree.rebalance (tree.depth - 1)

  expect-equals "e1,e0,c2,c1,c0,a1,a0,a,b,c,b0,b1,d0,d1,d2,f0,f1" (join tree)

  expect-equals "e1,e0,c2,c1,c0,a1,a0,a,b,c,b0,b1,d0,d1,d2,f0,f1" (join (Node.range tree 0 tree.line-count))
  expect-equals "e1,e0,c2,c1,c0" (join (Node.range tree 0 5))
  expect-equals "c2,c1,c0" (join (Node.range tree 2 5))
  expect-equals "c2,c1,c0,a1,a0,a" (join (Node.range tree 2 8))

  print
      tree.dump_

  400000.repeat:
    if it & 0xfff == 0: print it
    tree2 = Node.append tree2 "x$it"
    tree2 = tree2.rebalance (tree2.depth - 1)

  print "Depth $tree2.depth"
  
join node -> string:
  array := []
  node.do: array.add it
  return array.join ","

class ContainsMatcher extends LineMatcher:
  text/string
  required-text/RequiredText?
  constructor .text --required/bool:
    required-text = required ? (RequiredText text --ignore-case=false) : null
  matches line/string -> bool: return line.contains text

lines-test:
  expect-equals "one" (LinesNode.create "one".to-byte-array)

  text := "zero\none\n\nthree\nfour\n"
  expected := ["zero", "one", "", "three", "four", ""]
  new := : LinesNode.create text.to-byte-array
  expect-equals 6 (Node.line-count new.call)

  // A node that is split still looks the same.
  node := new.call
  tree := BinaryNode "first" node
  expect-not node.is-split
  expected.size.repeat: expect-equals expected[it] (node.line it)
  expect-not node.is-split
  expect-equals "three" (Node.range node 3 4)
  expect node.is-split
  expect-equals 7 tree.line-count
  expect-equals 2 tree.depth
  expect-equals "first,zero,one,,three,four," (join tree)
  expected.size.repeat: expect-equals expected[it] (node.line it)

  for from := 0; from < expected.size; from++:
    for to := from + 1; to <= expected.size; to++:
      part := Node.range new.call from to
      expect-equals to - from (Node.line-count part)
      buffer := io.Buffer
      Node.write part buffer
      expect-equals "$(expected[from..to].join "\n")\n" buffer.bytes.to-string

  // Only the nodes around a match are split.
  [true, false].do: | required |
    node = new.call
    nothing := ContainsMatcher "x" --required=required
    expect-identical node (Node.substitute node nothing 0: unreachable)
    expect-not node.is-split

    matcher := ContainsMatcher "o" --required=required
    numbers := []
    Node.do-matching node matcher 10: | line-number | numbers.add line-number
    expect-equals [10, 11, 14] numbers
    numbers = []
    Node.do-matching-reversed node matcher 10: | line-number | numbers.add line-number
    expect-equals [14, 11, 10] numbers
    expect-not node.is-split

    changed := Node.substitute node matcher 10: | line-number line |
      line-number == 11 ? NullNode.instance : "$line-number$line"
    expect-equals "10zero,,three,14four," (join changed)
    expect-equals "zero,one,,three,four," (join node)

  // Finds the text in both cases, but only ASCII letters have case.
  positions := : | text/string subject/string ignore-case/bool |
    found := []
    (RequiredText text --ignore-case=ignore-case).do subject.to-byte-array: | position |
      found.add position
      position + 1
    found
  expect-equals [0, 4, 8] (positions.call "foo" "foo Foo FOO fo" true)
  expect-equals [0] (positions.call "foo" "foo Foo FOO fo" false)
  expect-equals [1, 2] (positions.call "q" "aqQ" true)
  expect-equals [] (positions.call "[" "{" true)
  expect-equals [1] (positions.call "q" "aqQ" false)
  expect-equals [] (positions.call "foo" "" true)

  // Stop after the last line, where the next position is after the end.
  ["9", "q"].do: | text/string |
    count := 0
    (RequiredText text --ignore-case).do "a$text".to-byte-array:
      count++
      3
    expect-equals 1 count
