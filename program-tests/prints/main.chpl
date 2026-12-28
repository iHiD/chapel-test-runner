use Maze;

proc report(steps: int) {
  writeln("walked ", steps, "\tsteps");
}

write("a");
writeln();
move();
report(2);
writef("%i and %s\n", 3, "z");
writeln("over ",
        "lines");
writeln([1, 2], " ", (1, "b"), " ", 2.5, " ", true);
