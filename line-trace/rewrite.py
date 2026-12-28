"""Writes a traced copy of a Chapel program to stdout, with every line where it was.

Usage: rewrite.py <main.chpl> [--skip-lines 3,7]

Run it through $CHPL_HOME/util/config/run-in-venv-with-python-bindings.bash, which loads
chapel-py, the Python bindings to Chapel's own parser that ship in the Chapel package.

Before each statement the copy calls __worlds_trace.line(N), with the statement's line.
After a statement that sets a variable it calls __worlds_trace.changed(N, "name", name).
Each loop body starts by calling again(N) with the loop's line, and reports its index.
Each function body starts by reporting its formals on the function's first line.
A body without braces (`for i in r do x += i;`) gets braces, on the same lines.
Statements on the lines given to --skip-lines are left as they are, with everything inside them.
The tracer, WorldsTrace.chpl, is imported by a line added at the end of the copy.
"""

import sys

import chapel

ASSIGNMENTS = {"=", "+=", "-=", "*=", "/=", "%=", "**=", "&=", "|=", "^=", "<<=", ">>=", "&&=", "||=", "<=>"}
DECLARATION_WORDS = {b"var", b"const", b"ref", b"param", b"type", b"config", b"private", b"public", b"export", b"extern"}
DECLARATIONS = (chapel.Function, chapel.Record, chapel.Class, chapel.Union, chapel.Enum, chapel.Module,
                chapel.Use, chapel.Import, chapel.Comment, chapel.Interface, chapel.Implements,
                chapel.ExternBlock, chapel.Require, chapel.TypeQuery)
LOOPS = (chapel.For, chapel.Forall, chapel.Foreach, chapel.Coforall, chapel.While, chapel.DoWhile, chapel.BracketLoop)
PARALLEL = (chapel.Forall, chapel.Coforall, chapel.Cobegin, chapel.Begin, chapel.BracketLoop)
SKIPPED_METHODS = {"init", "init=", "postinit", "deinit"}


class Source:
    """The program's text, with which bytes are code (outside comments and strings)."""

    def __init__(self, text):
        self.lines = text.split(b"\n")
        self.code = [bytearray(len(line)) for line in self.lines]
        self._mark()

    def _mark(self):
        depth, quote = 0, None
        for number, line in enumerate(self.lines):
            column = 0
            while column < len(line):
                rest = line[column:]
                if depth:
                    if rest.startswith(b"/*"):
                        depth, column = depth + 1, column + 2
                    elif rest.startswith(b"*/"):
                        depth, column = depth - 1, column + 2
                    else:
                        column += 1
                elif quote:
                    if rest.startswith(b"\\"):
                        column += 2
                    elif rest.startswith(quote):
                        column, quote = column + len(quote), None
                    else:
                        column += 1
                elif rest.startswith(b"//"):
                    break
                elif rest.startswith(b"/*"):
                    depth, column = 1, column + 2
                elif rest.startswith(b'"""') or rest.startswith(b"'''"):
                    quote, column = rest[:3], column + 3
                elif rest[:1] in (b'"', b"'"):
                    quote, column = rest[:1], column + 1
                else:
                    self.code[number][column] = 1
                    column += 1

    def char(self, line, column):
        """The byte at a 1-based line and 0-based column, if it is code that isn't blank."""
        text = self.lines[line - 1]
        if column < len(text) and self.code[line - 1][column] and text[column:column + 1] not in b" \t\r":
            return text[column:column + 1]
        return None

    def before(self, line, column):
        """The last code byte before a position, with its position."""
        while line >= 1:
            while column > 0:
                column -= 1
                found = self.char(line, column)
                if found:
                    return found, line, column
            line -= 1
            column = len(self.lines[line - 1]) if line >= 1 else 0
        return None, 0, 0

    def after(self, line, column):
        """The first code byte at or after a position, with its position."""
        while line <= len(self.lines):
            while column < len(self.lines[line - 1]):
                found = self.char(line, column)
                if found:
                    return found, line, column
                column += 1
            line, column = line + 1, 0
        return None, 0, 0

    def word_before(self, line, column):
        """The word that ends at the last code byte before a position, with where it starts."""
        found, line, end = self.before(line, column)
        if not found:
            return None, line, column
        start = end
        text = self.lines[line - 1]
        while start > 0 and (text[start - 1:start].isalnum() or text[start - 1:start] == b"_"):
            start -= 1
        return text[start:end + 1], line, start


class Rewriter:
    def __init__(self, source, skip):
        self.source = source
        self.skip = skip
        # Each line's insertions, as (column, order, text). Insertions at one column keep the order they were made in.
        self.inserts = {}
        self.order = 0

    def insert(self, line, column, text):
        self.order += 1
        self.inserts.setdefault(line, []).append((column, self.order, text))

    def output(self):
        lines = []
        for number, text in enumerate(self.source.lines, start=1):
            pieces, last = [], 0
            for column, _, insert in sorted(self.inserts.get(number, [])):
                pieces += [text[last:column], insert.encode()]
                last = column
            pieces.append(text[last:])
            lines.append(b"".join(pieces))
        return b"\n".join(lines)

    # Positions

    def start(self, node):
        """Where a statement starts, as a line and a 0-based column. A declaration's location starts after `var`."""
        line, column = node.location().start()
        column -= 1
        if isinstance(node, (chapel.Variable, chapel.TupleDecl)):
            while True:
                word, word_line, word_column = self.source.word_before(line, column)
                if word not in DECLARATION_WORDS:
                    break
                line, column = word_line, word_column
        return line, column

    def end(self, node):
        """Where a statement ends, after its `;` if it has one."""
        line, column = node.location().end()
        column -= 1
        found, _, _ = self.source.before(line, column)
        if found == b";":
            return line, column
        found, next_line, next_column = self.source.after(line, column)
        if found == b";":
            return next_line, next_column + 1
        return line, column

    def braced(self, first):
        """Whether the body that starts with this statement is in braces."""
        line, column = self.start(first)
        found, _, _ = self.source.before(line, column)
        return found == b"{"

    # Names

    def variable(self, node, parallel):
        """The name of the student's variable that an expression stores into, if it can be reported."""
        while True:
            if isinstance(node, chapel.Dot):
                node = node.receiver()
            elif isinstance(node, chapel.FnCall) and not isinstance(node, chapel.OpCall):
                node = node.called_expression()
            else:
                break
        if not isinstance(node, chapel.Identifier):
            return None
        declaration = node.to_node()
        if not reportable(declaration):
            return None
        if parallel is not None and not inside(declaration, parallel):
            return None
        return node.name()

    def changed(self, line, names):
        return "".join(" __worlds_trace.changed(%d, \"%s\", %s);" % (line, name, name) for name in names)

    def declared(self, node):
        """The variables a declaration statement sets, in order."""
        if isinstance(node, chapel.Variable):
            return [node.name()] if reportable(node) and node.init_expression() is not None else []
        if isinstance(node, chapel.TupleDecl):
            # chapel-py gives no init_expression for a TupleDecl, but the initial value is its last child.
            if isinstance(list(node)[-1], (chapel.Variable, chapel.TupleDecl)):
                return []
            return [name for decl in node.decls() for name in self.declared_all(decl)]
        if isinstance(node, chapel.MultiDecl):
            decls = [decl for decl in node if isinstance(decl, (chapel.Variable, chapel.TupleDecl))]
            if decls and isinstance(decls[-1], chapel.Variable) and decls[-1].init_expression() is not None:
                return [name for decl in decls for name in self.declared_all(decl)]
            return [name for decl in decls for name in self.declared(decl)]
        return []

    def declared_all(self, node):
        if isinstance(node, chapel.Variable):
            return [node.name()] if reportable(node) else []
        if isinstance(node, chapel.TupleDecl):
            return [name for decl in node.decls() for name in self.declared_all(decl)]
        return []

    def stored(self, node, parallel):
        """The variables a simple statement sets: assignments, declarations, and method calls on a variable."""
        if isinstance(node, chapel.OpCall) and node.op() in ASSIGNMENTS:
            sides = list(node.actuals())
            targets = sides if node.op() == "<=>" else sides[:1]
            names = [self.variable(target, parallel) for target in targets]
        elif isinstance(node, (chapel.Variable, chapel.TupleDecl, chapel.MultiDecl)):
            names = self.declared(node)
        elif isinstance(node, chapel.FnCall) and isinstance(node.called_expression(), chapel.Dot):
            names = [self.variable(node.called_expression().receiver(), parallel)]
        else:
            names = []
        unique = []
        for name in names:
            if name and name not in unique:
                unique.append(name)
        return unique

    # Walking the tree

    def body(self, statements, prefix="", wrap=None, parallel=None):
        """Traces a list of statements that is the body of a compound statement.
        prefix runs first, each time the body starts. If the body has no braces, it gets them."""
        statements = [s for s in statements if not isinstance(s, chapel.Comment)]
        if not statements:
            return
        line, column = self.start(statements[0])
        if wrap is None:
            wrap = not self.braced(statements[0])
        if wrap:
            self.insert(line, column, "{ ")
        if prefix:
            self.insert(line, column, prefix)
        for statement in statements:
            self.statement(statement, parallel)
        if wrap:
            end_line, end_column = self.end(statements[-1])
            self.insert(end_line, end_column, " }")

    def statement(self, node, parallel):
        if isinstance(node, DECLARATIONS):
            if isinstance(node, chapel.Function):
                self.function(node)
            elif isinstance(node, (chapel.Record, chapel.Class, chapel.Union)):
                for decl in node.decls_or_comments():
                    if isinstance(decl, chapel.Function):
                        self.function(decl)
            elif isinstance(node, chapel.Module):
                for child in node:
                    self.statement(child, None)
            return
        if isinstance(node, chapel.Variable) and (node.kind() in ("param", "type") or node.is_config()):
            return

        line, column = self.start(node)
        if line in self.skip:
            return
        compound = self.compound(node, parallel)
        self.insert(line, column, "__worlds_trace.line(%d); " % line)
        if compound is None:
            names = self.stored(node, parallel)
            if names:
                end_line, end_column = self.end(node)
                self.insert(end_line, end_column, self.changed(line, names))
        else:
            compound()

    def compound(self, node, parallel):
        """For a statement that holds other statements, a function that traces what it holds."""
        line = node.location().start()[0]
        if isinstance(node, chapel.Label):
            return lambda: self.compound(node.loop(), parallel)()
        if isinstance(node, LOOPS):
            inner = node if isinstance(node, PARALLEL) else parallel
            prefix = ""
            # If the body starts on the loop's line, its first statement sends the line each time round.
            body = [s for s in node.body().stmts() if not isinstance(s, chapel.Comment)]
            if not isinstance(node, PARALLEL) and body and self.start(body[0])[0] != line:
                prefix += "__worlds_trace.again(%d); " % line
            # The index of a parallel loop takes many values at once, so it isn't reported.
            if isinstance(node, chapel.IndexableLoop) and node.index() is not None and not isinstance(node, PARALLEL):
                names = self.declared_all(node.index())
                prefix += self.changed(line, names).lstrip() + (" " if names else "")
            return lambda: self.body(node.body().stmts(), prefix, parallel=inner)
        if isinstance(node, chapel.Conditional):
            def trace():
                self.body(node.then_block().stmts(), parallel=parallel)
                if node.else_block() is not None:
                    self.body(node.else_block().stmts(), parallel=parallel)
            return trace
        if isinstance(node, chapel.Select):
            return lambda: [self.body(when.body().stmts(), parallel=parallel) for when in node.when_stmts()]
        if isinstance(node, chapel.Try):
            # A `try!` before one statement has no body of its own.
            try:
                body = [s for s in node.body().stmts() if not isinstance(s, chapel.Comment)]
            except RuntimeError:
                return None
            if not body or not self.braced(body[0]):
                return None
            def trace():
                self.body(body, parallel=parallel)
                for handler in node.handlers():
                    self.body(handler.body().stmts(), parallel=parallel)
            return trace
        if isinstance(node, chapel.Cobegin):
            return lambda: [self.body([task], wrap=True, parallel=node) for task in node.task_bodies()]
        if isinstance(node, (chapel.Begin, chapel.Sync, chapel.Serial, chapel.On, chapel.Local, chapel.Defer, chapel.Manage)):
            inner = node if isinstance(node, PARALLEL) else parallel
            return lambda: self.body(node.stmts(), parallel=inner)
        if isinstance(node, chapel.Block):
            return lambda: self.body(node.stmts(), wrap=False, parallel=parallel)
        return None

    def function(self, node):
        if node.linkage() in ("extern", "export") or node.return_intent() in ("param", "type"):
            return
        if node.name() in SKIPPED_METHODS or node.body() is None:
            return
        line = node.location().start()[0]
        if line in self.skip:
            return
        formals = [formal for formal in node.formals()
                   if isinstance(formal, chapel.Formal) and not formal.is_this()
                   and formal.intent() not in ("out", "type", "param") and formal.name() != "_"]
        prefix = self.changed(line, [formal.name() for formal in formals]).lstrip()
        self.body(node.body().stmts(), prefix + (" " if prefix else ""))


def reportable(declaration):
    """Whether a declaration is one of the student's variables, with a value the tracer can show."""
    if isinstance(declaration, chapel.Formal):
        return not declaration.is_this() and declaration.intent() not in ("type", "param")
    if isinstance(declaration, chapel.Variable):
        return not declaration.is_field() and declaration.kind() not in ("param", "type") and not declaration.is_config()
    return False


def inside(node, outer):
    (line, column), (outer_start, outer_end) = node.location().start(), (outer.location().start(), outer.location().end())
    return outer_start <= (line, column) <= outer_end


def main():
    path = sys.argv[1]
    skip = set()
    if len(sys.argv) > 3 and sys.argv[2] == "--skip-lines":
        skip = {int(line) for line in sys.argv[3].split(",") if line}

    with open(path, "rb") as file:
        text = file.read()
    context = chapel.Context()
    # Resolving names reports errors too, such as a module that isn't in the folder, and the build doesn't need them.
    with context.track_errors() as errors:
        modules = context.parse(path)
        if any(error.kind() == "syntax" for error in errors):
            sys.exit(1)
        rewriter = Rewriter(Source(text), skip)
        implicit = False
        for module in modules:
            if not isinstance(module, chapel.Module):
                continue
            if module.kind() == "implicit":
                implicit = True
                for child in module:
                    rewriter.statement(child, None)
            else:
                rewriter.statement(module, None)
                # A file that holds only modules can't have anything outside them, so each one imports the tracer
                # just before its closing brace.
                end_line, end_column = module.location().end()
                rewriter.insert(end_line, end_column - 2, " import WorldsTrace as __worlds_trace; ")
    ending = b"\nimport WorldsTrace as __worlds_trace;\n" if implicit else b""
    sys.stdout.buffer.write(rewriter.output() + ending)


main()
