module Maze {
  import Interop;

  // The pragma gives each function a hidden argument with the line of the code that calls it.
  // The compiler obeys the pragma in a user's module only on an inline function.

  // Moves the character one cell forward.
  pragma "insert line file info"
  inline proc move() {
    Interop.exec("move", __primitive("_get_user_line"));
  }

  // Turns the character 90 degrees to its left.
  pragma "insert line file info"
  inline proc turnLeft() {
    Interop.exec("turn_left", __primitive("_get_user_line"));
  }

  // Turns the character 90 degrees to its right.
  pragma "insert line file info"
  inline proc turnRight() {
    Interop.exec("turn_right", __primitive("_get_user_line"));
  }

  // Says whether the cell ahead of the character is free.
  pragma "insert line file info"
  inline proc canMove(): bool {
    return Interop.exec("can_move", __primitive("_get_user_line")) == "true";
  }

  // Says whether the cell to the character's left is free.
  pragma "insert line file info"
  inline proc canTurnLeft(): bool {
    return Interop.exec("can_turn_left", __primitive("_get_user_line")) == "true";
  }

  // Says whether the cell to the character's right is free.
  pragma "insert line file info"
  inline proc canTurnRight(): bool {
    return Interop.exec("can_turn_right", __primitive("_get_user_line")) == "true";
  }
}
