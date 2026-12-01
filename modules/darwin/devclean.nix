{ pkgs, ... }:

{
  # `devclean`: frees disk space by removing regenerable dev caches (Nix
  # garbage, uv, Gradle, unused mise Flutter versions, project node_modules
  # and build output). Run `devclean -n` to preview. Script: files/devclean.sh.
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "devclean";
      # Prepended to PATH; nix, uv, mise and gradle still come from the user's PATH.
      runtimeInputs = [
        pkgs.coreutils
        pkgs.findutils
        pkgs.gawk
        pkgs.gnugrep
      ];
      text = builtins.readFile ../../files/devclean.sh;
    })
  ];
}
