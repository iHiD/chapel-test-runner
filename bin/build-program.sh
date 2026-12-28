#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.chpl as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If the program doesn't compile, the script also sends an @error_raised event to the caller for each error.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "$1" || exit 1

output=$(mktemp)
chpl -o program main.chpl > "${output}" 2>&1
exit_code=$?
cat "${output}"

# Chapel's own parser gives a syntax error its columns. Loading it is slow, so the script loads it only for a syntax error.
if (( exit_code != 0 )); then
    if grep -q ': syntax error: ' "${output}"; then
        "${CHPL_HOME:-/usr/share/chapel/2.6}/util/config/run-in-venv-with-python-bindings.bash" python3 \
            "${runner_dir}/structured-errors/errors.py" compile "${output}"
    else
        python3 "${runner_dir}/structured-errors/errors.py" compile "${output}"
    fi
fi
rm "${output}"
exit "${exit_code}"
