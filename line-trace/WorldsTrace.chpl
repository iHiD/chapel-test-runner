// The tracer, which line-trace/rewrite.py imports at the end of a traced copy of main.chpl.
//
// It sends each line as it starts, and each change to a variable, on the pipe that carries
// the program's calls. Each event is one write and a flush, so the caller reads lines, changes
// and calls in the order they happened, and nothing is lost if the program halts or the
// library ends it with exit. The writer's own lock keeps apart the events of tasks that run
// at the same time, in a forall or a begin.
module WorldsTrace {
  use IO, IO.FormattedIO, CTypes;
  use OS.POSIX only getenv;

  private const lineLimit = 10000;
  private const valueLimit = 100;
  private const arrayLimit = 20;

  private const events = try! open(string.createCopyingBuffer(getenv("INTEROP_CALLS".c_str())),
                                   ioMode.cw).writer(locking=true);
  private var lines: atomic int;
  private var stopped: atomic bool;
  // The line of the last event, if that event started a line.
  private var lastLine: atomic int;

  private proc escape(text: string): string {
    return text.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r");
  }

  private proc send(event: string) {
    try! {
      events.write(event);
      events.flush();
    }
  }

  // A statement on this line is about to run.
  proc line(n: int) {
    if stopped.read() then return;
    start(n);
  }

  // A loop on this line is going round. The first time round, the loop's own
  // statement has only just sent the line, so it isn't sent again.
  proc again(n: int) {
    if stopped.read() || lastLine.read() == n then return;
    start(n);
  }

  private proc start(n: int) {
    if lines.fetchAdd(1) >= lineLimit {
      if !stopped.testAndSet() then send("@lines_stopped\t" + n:string + "\n");
      return;
    }
    lastLine.write(n);
    send("@line_started\t" + n:string + "\n");
  }

  // The statement on this line set this variable.
  proc changed(n: int, name: string, const ref value) {
    if stopped.read() then return;
    // The value is shown before the event is written. Showing a record can run the
    // student's own traced code, which sends events of its own.
    var text = show(value);
    if text.size > valueLimit then text = text[0..<valueLimit] + "...";
    lastLine.write(0);
    send("@variable_changed\t" + n:string + "\t" + escape(name) + "\t" + escape(text) + "\n");
  }

  proc show(const ref value: string): string {
    return '"' + value + '"';
  }

  // Reading a sync variable would empty it, so its value isn't shown.
  proc show(const ref value: sync): string {
    return "sync";
  }

  proc show(const ref value): string {
    if isAtomicType(value.type) then return show(value.read());
    // Showing all of a large array each time one element changes would be slow.
    if isArray(value) && value.rank == 1 && value.size > arrayLimit {
      var text = "";
      var shown = 0;
      for element in value {
        if shown == arrayLimit then break;
        text += (if shown > 0 then " " else "") + show(element);
        shown += 1;
      }
      return text + " ...";
    }
    return try! "%?".format(value);
  }
}
