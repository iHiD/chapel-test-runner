#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.chpl as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If a traced copy of main.chpl also compiles, that copy is the program, and it sends each line it runs.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.executed_lines\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
# This script runs Python with chapel-py, the bindings to Chapel's own parser that ship in the Chapel package.
with_chapel_py="${CHPL_HOME:-/usr/share/chapel/2.6}/util/config/run-in-venv-with-python-bindings.bash"

cd "$1" || exit 1
rm -rf .worlds .worlds-traced

# Builds a traced copy of main.chpl in .worlds, beside links to the folder's other files, so `use Maze;` still finds Maze.chpl.
# The copy keeps every line where it was, and Chapel names main.chpl in its messages as it was named on the command line,
# so a halt in the traced program names the same line of main.chpl as it would in the plain one.
# If the copy fails to compile but main.chpl compiles, the statements on the lines that failed are left untraced, once.
# If main.chpl fails too, its own errors are the build's output.
trace() {
    mkdir .worlds || return 1
    for file in *; do
        case "${file}" in main.chpl | program) ;; *) ln -s "../${file}" ".worlds/${file}" ;; esac
    done
    cp "${runner_dir}/line-trace/WorldsTrace.chpl" .worlds/ || return 1

    local skip="" attempt
    for attempt in 1 2; do
        "${with_chapel_py}" python3 "${runner_dir}/line-trace/rewrite.py" main.chpl --skip-lines "${skip}" > .worlds/main.chpl 2> /dev/null || return 1
        if (cd .worlds && chpl -o ../program main.chpl) > .worlds/output 2>&1; then
            cat .worlds/output
            return 0
        fi
        if (( attempt == 1 )) && ! chpl --no-codegen main.chpl > /dev/null 2>&1; then
            return 1
        fi
        skip=$(grep -o 'main\.chpl:[0-9]*' .worlds/output | cut -d: -f2 | sort -un | paste -sd, -)
        [ -n "${skip}" ] || return 1
    done
    return 1
}

# The run reads .worlds-traced to know whether the program sends its lines.
if trace; then
    touch .worlds-traced
    rm -r .worlds
    exit 0
fi
rm -rf .worlds
exec chpl -o program main.chpl
