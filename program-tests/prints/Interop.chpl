module Interop {
  use IO;
  use CTypes;
  use OS.POSIX only getenv;

  private proc pipe(variable: string, mode: ioMode): file {
    const path = getenv(variable.c_str());
    if path == nil {
      try! stderr.writeln("INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.");
      exit(1);
    }
    try! {
      return open(string.createCopyingBuffer(path), mode);
    }
  }

  private const calls = try! pipe("INTEROP_CALLS", ioMode.cw).writer(locking=false);
  private const replies = try! pipe("INTEROP_REPLIES", ioMode.r).reader(locking=false);

  // exit is not an error, so a student's catch block can't keep the program alive.
  private proc stop(code: int): string {
    try! stdout.flush();
    exit(code);
  }

  // Sends a call with the line of the student's code that made it, and returns the reply's value.
  proc exec(name: string, line: int, args: string...?n): string {
    var call = name + "\t" + line:string;
    for arg in args do call += "\t" + arg;
    return send(call);
  }

  proc exec(name: string, line: int): string {
    return send(name + "\t" + line:string);
  }

  private proc send(call: string): string {
    var reply: string;
    try {
      calls.writeln(call);
      calls.flush();
      if !replies.readLine(reply, stripNewline=true) then stop(1);
    } catch {
      stop(1);
    }

    const (status, _, value) = reply.partition("\t");
    select status {
      when "ok" do return value;
      when "done" do return stop(0);
      otherwise do return stop(1);
    }
  }

  exec("program_started", 0);
}
