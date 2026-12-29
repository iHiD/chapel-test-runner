use Maze;

proc check(n: int) throws {
  if n > 1 then throw new IllegalArgumentError("too many\tsteps");
}

move();
check(2);
