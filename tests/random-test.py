#!/usr/bin/env python3
# Copyright (C) 2027 Toitware ApS.
# Use of this source code is governed by a Zero-Clause BSD license that can
# be found in the tests/TESTS_LICENSE file.

"""
Runs random scripts in ted and in GNU ed, and compares the output.

The scripts don't use the features where ted deliberately differs from ed, so
any difference is a bug in ted, or a difference that we didn't know about.  The
text of error messages is not compared.

The file is loaded in blocks of different sizes.

Compile ted first, for example with 'make build', since this runs it many times.
"""

import argparse
import concurrent.futures
import os
import random
import shutil
import subprocess
import sys
import tempfile

ED_TIMEOUT = 2
TED_TIMEOUT = 20
BLOCK_SIZES = [None, 4, 16, 40, 100, 1000, 1000]
REGEXPS = ["a", "b", "x", "^a", "c$", "^$", ".", "[ab]", "zz", "a*b", "[^a]", "b\\{2\\}", "\\(a\\)b"]


class Generator:
    def __init__(self, seed, files):
        self.random = random.Random(seed)
        self.files = files
        # In ed a line loses its marks when it is changed, so a script has either
        # marks, or commands that change lines.
        self.with_marks = self.chance(0.25)
        # Whether we are making the command list of a 'g' or 'v' command.
        self.in_list = False

    def chance(self, probability):
        return self.random.random() < probability

    def pick(self, *choices):
        return self.random.choice(choices)

    def regexp(self):
        return self.random.choice(REGEXPS)

    def search(self):
        delimiter = self.pick("/", "?")
        return delimiter + self.pick(self.regexp(), self.regexp(), "") + delimiter

    def line(self):
        """An address of a single line that is not line 0, unless it is an error."""
        if self.with_marks and self.chance(0.3): return "'" + self.pick("a", "b")
        if self.chance(0.35): return self.search()
        return self.pick(".", "$", "1", "2", "3", "+1", ".+2", "1 1", ". +1")

    def address(self):
        """An address of a single line.  Could be line 0."""
        if self.chance(0.3): return ""
        return self.line() + self.pick("", "", "", "+1", "-1", " -2", "+1-1", " ")

    def range(self):
        # Lines that a 'g' command has not visited yet.
        if self.in_list and self.chance(0.4): return self.pick(".+1,$", ".,$", ".+1,.+2", ".+2")
        kind = self.random.randrange(10)
        if kind < 4: return self.address()
        if kind == 4: return self.pick(",", "%", ".,$", ".,.+1", " , ")
        # The line before a semicolon becomes the current line.  In ed that could
        # be line 0.
        separator = self.pick(",", ";")
        first = self.line() if separator == ";" else self.address() or "."
        result = first + separator + (self.address() or ".")
        if kind == 5: result = self.pick("1", ".", "$", "2") + "," + result
        return result

    def text(self, minimum):
        return [self.pick("new a", "xx", "b", "") for _ in range(self.random.randint(minimum, 2))] + ["."]

    def suffix(self):
        return self.pick("", "", "", "p", "n", "l", "pn")

    def command(self):
        """A command that can be anywhere.  Returns a list of lines."""
        names = "ppnlaiiyytttmm=rz#"
        # In an empty document ed accepts a mark that isn't there as line 0, so
        # nothing is deleted if there are marks.
        names += "kkkkk" if self.with_marks else "xxssssjjccddd"
        name = self.random.choice(names)
        if name in "pnl": return [self.range() + name]
        if name in "dyj": return [self.range() + name + self.suffix()]
        # Without any text, 'a' and 'i' can go to line 0 in ed.
        if name in "ai": return [self.address() + name + self.suffix()] + self.text(1)
        if name == "c": return [self.range() + name] + self.text(0)
        if name in "mt":
            # Copying many lines for each line makes the text grow exponentially.
            lines = self.address() if name == "t" and self.in_list else self.range()
            return [lines + name + self.pick("", "0", "1", "2", "$", ".", "+1", "-1", "/a/") + self.suffix()]
        if name == "k": return [self.address() + "k" + self.pick("a", "b")]
        if name == "r":
            file = self.random.choice(self.files)
            # In ed, reading an empty file after line 0 goes to line 0.
            return [(self.line() if file.endswith("empty") else self.address()) + "r " + file]
        if name == "z": return [self.address() + "z" + self.pick("1", "2n", "4")]
        if name == "#": return [self.address() + "# comment"]
        if name == "s": return [self.range() + "s/" + self.pick(self.regexp(), self.regexp(), "") + "/"
                + self.pick("Q", "", "ab", "<&>", "\\&", "a") + "/" + self.pick("", "g", "2", "p", "gn")]
        return [self.address() + name]

    def repeated_substitute(self):
        return [self.range() + "s" + self.pick("", "r", "2")]

    def splitting_substitute(self):
        """A substitution with a newline in the replacement."""
        # If there is an error, then ed runs the second line as a command, so there
        # is a line before it, and the address is one that can't fail.
        newline = "\n" if self.in_list else "\\\n"
        command = ".s/" + self.regexp() + "/" + self.pick("", "q", "&") + newline + self.pick("", "zz", "&") + "/" + self.pick("", "g", "2")
        return command.split("\n")

    def global_command(self):
        commands = []
        self.in_list = True
        for _ in range(self.pick(1, 1, 1, 2, 2, 3)):
            if not self.with_marks and self.chance(0.1):
                commands += self.splitting_substitute()
            elif self.chance(0.05):
                commands += [""]
            else:
                commands += self.command()
        self.in_list = False
        address = self.pick("", "", "", "1,$", "1,$-1", "$", "1")
        commands[0] = address + self.pick("g", "g", "v") + "/" + self.regexp() + "/" + commands[0]
        return [line + "\\" for line in commands[:-1]] + commands[-1:]

    def add_lines(self):
        """Makes sure that the addresses of the next command are valid."""
        return ["$a", "line", "last", "."]

    def script(self):
        # Sets the regular expression that an empty one repeats.
        result = ["g/zz/p"]
        if self.with_marks: result += ["1ka", "$kb"]
        for _ in range(self.random.randint(1, 4)):
            kind = self.random.random()
            if kind < 0.55:
                # If there is an error in the address, then ed runs the rest of the
                # command list as commands.
                result += self.add_lines() + self.global_command()
            elif kind < 0.6:
                result += [""]
            elif kind < 0.7 and not self.with_marks:
                result += self.add_lines() + self.splitting_substitute()
            elif kind < 0.75 and not self.with_marks:
                result += self.repeated_substitute()
            else:
                result += self.command()
        # Show the current line, all lines, the size, and the marks.
        result += [".n", ",n", "w"]
        if self.with_marks: result += ["'an", "'bn"]
        return result + ["Q"]

    def document(self):
        size = self.pick(1, 2, 3, 5, 9, 9, 20, 40)
        return ["".join(self.pick(*"abcx ") for _ in range(self.random.randint(0, 5))) for _ in range(size)]


def run(command, timeout, path, document, script):
    """Returns the output and the file that was written, or None if it takes too long."""
    with open(path, "w") as file: file.write(document)
    try:
        result = subprocess.run(command + [path], input=script, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None
    lines = ["?" if line.startswith("?") else line for line in result.stdout.split("\n")]
    with open(path) as file: written = file.read()
    errors = "" if command[0] == "ed" else result.stderr
    return "\n".join(lines) + errors + "--- Written:\n" + written


def test(seed, arguments, directory, files):
    generator = Generator(seed, files)
    path = os.path.join(directory, "input-%d" % seed)
    document = "".join(line + "\n" for line in generator.document())
    script = "\n".join(generator.script()) + "\n"
    block_size = generator.random.choice(BLOCK_SIZES)
    options = [] if block_size is None else ["--test-block-size=%d" % block_size]
    expected = run(["ed"], ED_TIMEOUT, path, document, script)
    # The text can still grow very big.
    if expected is None or len(expected) > 100000: return "skipped"
    actual = run([arguments.ted] + options, TED_TIMEOUT, path, document, script)
    if actual == expected: return None
    return "\n".join([
        "Seed %d differs.  Options: %s" % (seed, " ".join(options)),
        "--- File:", document + "--- Script:", script + "--- Output of ed:", expected,
        "--- Output of ted:", "Timeout" if actual is None else actual])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("ted", help="the compiled ted")
    parser.add_argument("--seed", type=int, help="the first seed, by default a random one")
    parser.add_argument("--count", type=int, default=1000, help="the number of scripts")
    parser.add_argument("--jobs", type=int, default=4, help="the number of scripts to run at the same time")
    parser.add_argument("--show", type=int, default=3, help="the number of differences to print")
    arguments = parser.parse_args()
    arguments.ted = os.path.abspath(arguments.ted)
    if not shutil.which("ed"): sys.exit("GNU ed is not installed")
    if arguments.seed is None: arguments.seed = random.randrange(1000000000)

    print("Running %d scripts with --seed=%d" % (arguments.count, arguments.seed))
    with tempfile.TemporaryDirectory() as directory:
        files = []
        for name, text in [("two", "x\ny\n"), ("empty", ""), ("five", "a\nb\n\nabc\nx\n")]:
            files.append(os.path.join(directory, name))
            with open(files[-1], "w") as file: file.write(text)
        with concurrent.futures.ThreadPoolExecutor(arguments.jobs) as executor:
            seeds = range(arguments.seed, arguments.seed + arguments.count)
            results = list(executor.map(lambda seed: test(seed, arguments, directory, files), seeds))
    skipped = results.count("skipped")
    differences = [result for result in results if result and result != "skipped"]
    # The shortest ones are the easiest to understand.
    for difference in sorted(differences, key=len)[:arguments.show]:
        print(difference)
        print("=" * 40)
    print("%d differences, %d skipped" % (len(differences), skipped))
    return 1 if differences else 0


if __name__ == "__main__":
    sys.exit(main())
