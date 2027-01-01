Just a bit of fun, writing a text editor to relax.

## Differences from ed

The line editor, `ted`, follows GNU ed.  It deliberately differs in these ways:

- Regular expressions have the syntax of GNU sed without `-E`.  For example,
  `\t` is a tab.
- `%` in the replacement of an `s` command has no special meaning.  In ed a
  replacement that is just `%` means the previous replacement.
- `s/re/text` without the final delimiter doesn't print the line.
- `s/a*/text/g` works even if there are empty matches, like in sed.  In ed it is
  an error.
- When an `s` without a regular expression repeats the last substitution, the
  flags `g` and `p` turn on replacing all matches and printing, and `n` also
  works.  In ed, `g` and `p` toggle, so `g/re/sg` would treat every other line
  differently.  In a command list, such an `s` doesn't print the line.
- `0a` or `0i` without any text moves to line 1, since there is no line 0 to
  move to.  For the same reason, `0;` only affects where a search starts.
- If there is an error in a `g` or `v` command itself, the rest of its command
  list is skipped.  In ed, the remaining lines are run as commands.  The same
  goes for an `s` command with newlines in the replacement.
- `u` can be repeated to undo more changes, and `U` redoes them.  In ed, the
  second `u` undoes the first one.  They can't be used in a command list.
- After an undo, the document only counts as saved if it is the version that was
  written.  In ed, `q` doesn't warn if you write, undo and quit.
- `u` also undoes an `e` or `E`, and then goes back to the previous file name.  In
  ed, they can't be undone.
- `e` keeps the cut buffer, so lines can be copied from one file to another with
  `y`, `e` and `x`.
- A mark stays with its text when a line is edited, joined, split, or cut and put
  back with `x`.  In ed, changing or deleting a line removes its marks.
- The marks belong to the version of the document, so `u` also restores the marks
  that version had.  In ed, a mark that was set after the change survives `u`.
- After a warning about unsaved changes, `q` or `e` only works if it is the next
  command.  In ed, there can be other commands that don't change anything first.
- If `e` can't read a file that exists, you keep the document you had.  In ed, you
  get an empty document with the name of that file.
- Errors are always followed by a message, as if the `H` command had been used.

These parts of ed are not implemented:

- The commands `G`, `h`, `H`, `P`, `V` and `!`, and using `!` and a command
  instead of a file name.
- For `g` and `v`: leaving out the final delimiter, and `q` in the
  command list.
- Letters and the characters ``[ ] ^ _ ` { | } ~`` as delimiters.
