{
  # Result of `nix flake init -t nix-darwin/master` command as documented in nix-darwin setup.
  description = "Example nix-darwin system flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin/master";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # devenv — pinned to the upstream release, not the nixpkgs snapshot.
    # nixpkgs-unstable lags devenv by a release or two (it carried 2.1.2 while
    # upstream had shipped 2.2), so take the package straight from cachix's
    # flake. Deliberately NOT `inputs.nixpkgs.follows = "nixpkgs"`: devenv pins
    # its own `devenv-nixpkgs/rolling` and building against a different nixpkgs
    # misses every binary from https://devenv.cachix.org (already configured as
    # a substituter in /etc/nix/nix.custom.conf) and rebuilds the Rust CLI plus
    # a patched Nix from source.
    #
    # `latest` is the moving tag upstream's own install docs use
    # (`nix profile install github:cachix/devenv/latest`); it always points at
    # the newest release. The flake.lock still pins the resolved rev, so builds
    # stay reproducible — run `nix flake update devenv` to pick up a new release.
    devenv.url = "github:cachix/devenv/latest";

    # ============================================================================
    # home-manager (OPTIONAL - currently commented out)
    # ============================================================================
    # home-manager manages user-level configuration files (dotfiles) declaratively.
    # It's useful for managing configs like .zshrc, .gitconfig, vim settings, etc.
    #
    # To enable home-manager:
    # 1. Uncomment the lines below
    # 2. Add home-manager.darwinModules.home-manager to the modules list
    # 3. Configure it in a separate home.nix or within your configuration
    #
    # See: https://nix-community.github.io/home-manager/
    #
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nix-darwin,
      nixpkgs,
      sops-nix,
      home-manager,
      ...
    }:
    let
      configuration =
        { pkgs, ... }:
        {
          networking.hostName = "Janezs-Mac-mini";

          # List packages installed in system profile. To search by name, run:
          # $ nix-env -qaP | grep wget
          environment.systemPackages = [
            pkgs.vim
          ];

          # Necessary for using flakes on this system.
          nix.settings.experimental-features = "nix-command flakes";

          # Enable alternative shell support in nix-darwin.
          # programs.fish.enable = true;

          # Set Git commit hash for darwin-version.
          system.configurationRevision = self.rev or self.dirtyRev or null;

          # Used for backwards compatibility, please read the changelog before changing.
          # $ darwin-rebuild changelog
          system.stateVersion = 6;

          # The platform the configuration will be used on.
          # This will be automatically detected during bootstrap
          nixpkgs.hostPlatform = "aarch64-darwin";

          # Required for Determinate:
          nix.enable = false; # Disable nix-darwin’s Nix management

          # Determinate reads extra settings from /etc/nix/nix.custom.conf.
          # nix.settings has no effect while nix.enable is false.
          environment.etc."nix/nix.custom.conf".text = ''
            trusted-users = root dz0ny
            # Hard-link identical files in the store after each build.
            auto-optimise-store = true
          '';

          # Primary user (required by nix-darwin for homebrew, system.defaults, etc.)
          system.primaryUser = "dz0ny";

          # Homebrew is no longer managed by nix-darwin. Anything already
          # installed via `brew` stays installed and is managed manually.
          homebrew.enable = false;

          # Enable if you want to allow unfree packages (e.g. some fonts, or certain applications). Leave false to avoid them entirely.
          # nixpkgs.config.allowUnfree = true;
        };
    in
    {
      # Nix code formatter (run with `nix fmt`).
      formatter."aarch64-darwin" = nixpkgs.legacyPackages."aarch64-darwin".nixfmt;

      # Build darwin flake using:
      # $ darwin-rebuild build --flake .#Janezs-Mac-mini
      darwinConfigurations."Janezs-Mac-mini" = nix-darwin.lib.darwinSystem {
        # Flake inputs reachable from every module as `inputs` (nix-overlays.nix
        # uses it to pull devenv from its own flake instead of nixpkgs).
        specialArgs = { inherit inputs; };
        modules = [
          configuration
          ./.nixmac
          inputs.sops-nix.darwinModules.sops
          home-manager.darwinModules.home-manager
          ./modules/darwin
          ./nix-overlays.nix
        ];
      };
    };
}
