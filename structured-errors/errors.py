"""Sends the errors in chpl's output, or in a program's error output, as @error_raised events.

Usage:
  errors.py compile <file with chpl's output>   (run in the folder that holds main.chpl)
  errors.py runtime <file with the program's error output>

The events are added to the file or pipe named by INTEROP_CALLS.
Run through $CHPL_HOME/util/config/run-in-venv-with-python-bindings.bash, the script also
gives a syntax error its columns, from Chapel's own parser.
"""

import os
import re
import sys

# main.chpl:3: error: 'missing' undeclared (first use this function)
# main.chpl:2: syntax error: near ';'
# error: 'nil' has multiple definitions, redefined at:
MESSAGE = re.compile(r"^(?:(?P<file>[^\s:]+):(?P<line>\d+): )?(?P<what>error|syntax error): (?P<message>.*)$")
# main.chpl:2: In function 'f':
CONTEXT = re.compile(r"^[^\s:]+:\d+: In (?:function|method|initializer|iterator) ")
# uncaught Error: boom
UNCAUGHT = re.compile(r"^uncaught (?P<type>[\w.]+): ?(?P<message>.*)$")
#   main.chpl:2: thrown here
PLACE = re.compile(r"^  (?P<file>[^\s:]+):(?P<line>\d+): (?P<what>thrown here|uncaught here)$")


def escape(text):
    return text.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r")


def event(*fields):
    return "\t".join(escape(str(field)) for field in fields) + "\n"


def place(file, line):
    """The line and the extra fields for an error in a file, which name the file when it isn't main.chpl."""
    if file in (None, "main.chpl"):
        return line or "", []
    return "", ["file", file]


def syntax_columns(path, line):
    """The columns of the first syntax error on a line, from Chapel's parser, if it can be loaded."""
    try:
        import chapel
    except ImportError:
        return []
    context = chapel.Context()
    with context.track_errors() as errors:
        context.parse(path)
    for error in errors:
        location = error.location()
        (start_line, start_column), (end_line, end_column) = location.start(), location.end()
        if error.kind() == "syntax" and str(start_line) == line:
            return ["start_column", start_column, "end_line", end_line, "end_column", end_column]
    return []


def compile_errors(lines):
    """One event for each error in chpl's output, with its notes and context in raw. Only the first syntax error is sent."""
    events, context = [], []
    for text in lines:
        match = MESSAGE.match(text)
        if match:
            kind = "syntax" if match["what"] == "syntax error" else "compile"
            if kind == "syntax" and any(e["kind"] == "syntax" for e in events):
                break
            events.append({"kind": kind, "file": match["file"], "line": match["line"],
                           "message": match["message"], "raw": context + [text]})
            context = []
        elif CONTEXT.match(text):
            context = [text]
        elif events and (text.startswith(" ") or ": note: " in text or text.startswith("note: ")):
            events[-1]["raw"].append(text)
        else:
            context = []

    out = []
    for error in events:
        line, extra = place(error["file"], error["line"])
        if error["kind"] == "syntax" and line:
            extra += syntax_columns("main.chpl", line)
        out.append(event("@error_raised", error["kind"], line, "", error["message"], *extra, "raw", "\n".join(error["raw"])))
    return out


def runtime_errors(lines):
    """The events for the error that stopped the program: a halt or failed check, or an error nobody caught."""
    for index, text in enumerate(lines):
        match = UNCAUGHT.match(text)
        if match:
            message, places = [match["message"]], []
            for rest in lines[index + 1:]:
                found = PLACE.match(rest)
                if found:
                    places.append(found)
                elif places:
                    break
                else:
                    message.append(rest)
            raw = lines[index:index + len(message) + len(places)]
            thrown = places[0] if places else None
            line, extra = place(thrown["file"], thrown["line"]) if thrown else ("", [])
            out = [event("@error_raised", "runtime", line, match["type"], "\n".join(message), *extra, "raw", "\n".join(raw))]
            for found in places:
                out.append(event("@error_frame_added", found["line"], found["file"], ""))
            return out

        match = MESSAGE.match(text)
        if match:
            message = match["message"]
            if message.startswith("halt reached - "):
                message = message[len("halt reached - "):]
            notes = [note for note in lines[index + 1:] if note.startswith("note: ")]
            message = "\n".join([message] + [note[len("note: "):] for note in notes])
            line, extra = place(match["file"], match["line"])
            raw = "\n".join([text] + notes)
            return [event("@error_raised", "runtime", line, "", message, *extra, "raw", raw)]
    return []


def main():
    mode, path = sys.argv[1], sys.argv[2]
    with open(path, errors="replace") as file:
        lines = file.read().splitlines()
    events = compile_errors(lines) if mode == "compile" else runtime_errors(lines)
    calls = os.environ.get("INTEROP_CALLS")
    if events and calls:
        with open(calls, "a") as pipe:
            pipe.write("".join(events))


main()
