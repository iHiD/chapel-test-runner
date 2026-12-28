// Sends each print of the student's program on the calls pipe, with the line that made it.
// bin/build-program.sh adds overrides.chpl to the end of a copy of main.chpl, and those
// overrides call this module.
module WorldsStdout {
  use IO, IO.FormattedIO;
  use CTypes;
  use OS.POSIX only getenv;

  // Each event is one write and a flush, so prints stay in order with world calls
  // and nothing is lost if the program halts. The writer's own lock keeps the events
  // of tasks that print at the same time apart.
  private const events = try! open(string.createCopyingBuffer(getenv("INTEROP_CALLS".c_str())),
                                   ioMode.cw).writer(locking=true);

  proc escape(text: string): string {
    return text.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r");
  }

  // The text that writeln and write print for their arguments.
  proc text(const args ...?k): string {
    var result = "";
    for param i in 0..<k do result += try! "%?".format(args(i));
    return result;
  }

  // The text that writef prints.
  proc formatted(fmt, const args ...?k): string {
    return (try! fmt.format((...args))):string;
  }

  proc formatted(fmt): string {
    return (try! fmt.format()):string;
  }

  proc written(line: int, text: string) {
    try! {
      events.write("@stdout_written\t" + line:string + "\t" + escape(text) + "\n");
      events.flush();
    }
  }
}
