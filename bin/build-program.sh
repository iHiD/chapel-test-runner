#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.chpl as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If a copy of main.chpl with line-aware prints also compiles, that copy is the program, and it sends each print with its line.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "$1" || exit 1
rm -rf .worlds .worlds-stdout

# Builds a copy of main.chpl in .worlds, beside links to the folder's other files, so `use Maze;` still finds Maze.chpl.
# The lines added at the end define writeln, write and writef in the student's own module.
# Chapel prefers those to the standard ones, and the pragma on each gives it the line of the code that calls it.
# Chapel names main.chpl in its messages as it was named on the command line, so the copy's messages name main.chpl too.
mkdir .worlds
for file in *; do
    case "${file}" in main.chpl | program) ;; *) ln -s "../${file}" ".worlds/${file}" ;; esac
done
cp "${runner_dir}/stdout-per-line/WorldsStdout.chpl" .worlds/
{ cat main.chpl && printf '\n' && cat "${runner_dir}/stdout-per-line/overrides.chpl"; } > .worlds/main.chpl
(cd .worlds && chpl -o ../program main.chpl) > .worlds/output 2>&1
exit_code=$?

# The run reads .worlds-stdout to know whether the program sends its prints.
if (( exit_code == 0 )); then
    cat .worlds/output
    touch .worlds-stdout
    rm -r .worlds
    exit 0
fi

# If the messages name lines of the student's own code and no others, the copy failed for the same reasons as main.chpl would.
# Otherwise the lines added to the copy caused the failure, so main.chpl is compiled as it is.
last_student_line=$(( $(wc -l < main.chpl) + 1 ))
named_lines=$(grep -o 'main\.chpl:[0-9]*' .worlds/output | cut -d: -f2)
if [ -n "${named_lines}" ] && awk -v last="${last_student_line}" '$1 > last { exit 1 }' <<< "${named_lines}"; then
    cat .worlds/output
    rm -r .worlds
    exit "${exit_code}"
fi
rm -r .worlds
exec chpl -o program main.chpl
