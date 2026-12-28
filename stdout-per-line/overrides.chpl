import WorldsStdout as __worlds_stdout;
pragma "insert line file info" inline proc writeln(const args ...?k) { __worlds_stdout.written(__primitive("_get_user_line"), __worlds_stdout.text((...args)) + "\n"); }
pragma "insert line file info" inline proc writeln() { __worlds_stdout.written(__primitive("_get_user_line"), "\n"); }
pragma "insert line file info" inline proc write(const args ...?k) { __worlds_stdout.written(__primitive("_get_user_line"), __worlds_stdout.text((...args))); }
pragma "insert line file info" inline proc writef(fmt: ?t, const args ...?k) where isStringType(t) || isBytesType(t) { __worlds_stdout.written(__primitive("_get_user_line"), __worlds_stdout.formatted(fmt, (...args))); }
pragma "insert line file info" inline proc writef(fmt: ?t) where isStringType(t) || isBytesType(t) { __worlds_stdout.written(__primitive("_get_user_line"), __worlds_stdout.formatted(fmt)); }
