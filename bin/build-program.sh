#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.chpl as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If a traced copy of main.chpl with line-aware prints also compiles, that copy is the program,
# and it sends each line it runs and each print with its line.
# If the program doesn't compile, the script also sends an @error_raised event to the caller for each error.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
# This script runs Python with chapel-py, the bindings to Chapel's own parser that ship in the Chapel package.
with_chapel_py="${CHPL_HOME:-/usr/share/chapel/2.6}/util/config/run-in-venv-with-python-bindings.bash"

cd "$1" || exit 1
rm -rf .worlds .worlds-traced .worlds-stdout

# Compiles main.chpl as the student wrote it. If it fails, sends its errors as events.
# Chapel's own parser gives a syntax error its columns. Loading it is slow, so the script loads it only for a syntax error.
compile_plain() {
    local output exit_code
    output=$(mktemp)
    chpl -o program main.chpl > "${output}" 2>&1
    exit_code=$?
    cat "${output}"
    if (( exit_code != 0 )); then
        if grep -q ': syntax error: ' "${output}"; then
            "${with_chapel_py}" python3 "${runner_dir}/structured-errors/errors.py" compile "${output}"
        else
            python3 "${runner_dir}/structured-errors/errors.py" compile "${output}"
        fi
    fi
    rm "${output}"
    return "${exit_code}"
}

# Compiles a copy of main.chpl in .worlds, beside links to the folder's other files, so `use Maze;` still finds Maze.chpl.
# $1: "trace" to trace the copy's lines, with $2 the lines to leave untraced, or "prints" for line-aware prints only.
# The copy keeps every line where it was, and Chapel names main.chpl in its messages as it was named on the command line,
# so a halt in the copy names the same line of main.chpl as it would in the plain program.
# The lines added at the end define writeln, write and writef in the student's own module, and Chapel prefers those to the standard ones.
compile_copy() {
    rm -rf .worlds
    mkdir .worlds || return 1
    for file in *; do
        case "${file}" in main.chpl | program) ;; *) ln -s "../${file}" ".worlds/${file}" ;; esac
    done
    cp "${runner_dir}/line-trace/WorldsTrace.chpl" "${runner_dir}/stdout-per-line/WorldsStdout.chpl" .worlds/ || return 1
    if [ "$1" = trace ]; then
        "${with_chapel_py}" python3 "${runner_dir}/line-trace/rewrite.py" main.chpl --skip-lines "$2" > .worlds/traced.chpl 2> /dev/null || return 1
    else
        cp main.chpl .worlds/traced.chpl
    fi
    { cat .worlds/traced.chpl && printf '\n' && cat "${runner_dir}/stdout-per-line/overrides.chpl"; } > .worlds/main.chpl
    rm .worlds/traced.chpl
    (cd .worlds && chpl -o ../program main.chpl) > .worlds/output 2>&1
}

# The run reads .worlds-traced and .worlds-stdout to know whether the program sends its lines and its prints.
finish() {
    for marker in "$@"; do touch "${marker}"; done
    rm -rf .worlds
    exit 0
}

if compile_copy trace ""; then
    cat .worlds/output
    finish .worlds-traced .worlds-stdout
fi

# If the copy fails, main.chpl is compiled as it is, so the build's errors describe main.chpl as the student wrote it.
# If main.chpl compiles, the statements on the lines named in the copy's errors are left untraced, once.
# If that copy fails too, a copy with line-aware prints and no tracing is tried.
skip=$(grep -o 'main\.chpl:[0-9]*' .worlds/output | cut -d: -f2 | sort -un | paste -sd, -)
rm -rf .worlds
compile_plain || exit $?
if [ -n "${skip}" ] && compile_copy trace "${skip}"; then
    finish .worlds-traced .worlds-stdout
fi
if compile_copy prints; then
    finish .worlds-stdout
fi
# The plain program from compile_plain is left in the folder.
rm -rf .worlds
[ -x program ] || chpl -o program main.chpl > /dev/null 2>&1
exit 0
