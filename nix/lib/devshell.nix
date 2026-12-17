{ pkgs }:
pkgs.mkShell {
  packages = [ pkgs.gcx ];
}
