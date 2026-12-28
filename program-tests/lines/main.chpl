use Maze;

proc walk(steps: int): int {
  var done = 0;
  for 1..steps {
    move();
    done += 1;
  }
  return done;
}

const walked = walk(2);
turnLeft(); turnLeft();
var path = [walked, 3];
path[1] = 4;
var text = "a\tb";
if canMove() then move();
