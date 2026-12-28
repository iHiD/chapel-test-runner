use Maze;

proc pick(i: int): int {
  var steps = [1, 2, 3];
  return steps[i];
}

move();
writeln(pick(7));
