#!/usr/bin/env bash

# Synopsis:
# Run the program in a folder once, after bin/build-program.sh has built it.

# Arguments:
# $1: path to the folder that holds the program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
# A program built from a traced copy of main.chpl sends each line it runs,
# and one built with line-aware prints sends each print with its line.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    features='programs.stdout'
    [ -e "$1/.worlds-traced" ] && features+=$'\tprograms.executed_lines'
    features+=$'\tprograms.structured_errors'
    [ -e "$1/.worlds-stdout" ] && features+=$'\tprograms.stdout_per_line'
    printf '@launched\t%s\n' "${features}" >&9
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "$1" || exit 1

if [ ! -x program ]; then
    echo "$1 has no built program. Run bin/build-program.sh first." >&2
    exit 1
fi

# The program's error output goes through a file, so the error that stopped it can be sent as an event.
# It still reaches the error output as it was.
error_output=$(mktemp)
./program 2> "${error_output}"
exit_code=$?
cat "${error_output}" >&2
if (( exit_code != 0 )); then
    python3 "${runner_dir}/structured-errors/errors.py" runtime "${error_output}"
fi
rm "${error_output}"
exit "${exit_code}"
