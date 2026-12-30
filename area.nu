# A file's area: its second and third folders, leaving out any src, as
# server/api/src/routes/x.rs is "api routes"; its folder when it has only
# one, and top for a file in none.
export def main [path: string, top: string]: nothing -> string {
  let dirs = $path | split row / | drop 1 | where $it != src
  match ($dirs | length) {
    0 => $top
    1 => $dirs.0
    _ => ($dirs | slice 1..2 | str join " ")
  }
}
