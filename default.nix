{
    # nixpkgs is pinned to a commit of the nixos-26.11 branch, for reproducible builds.
    pkgs ? import (fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/02a9f7a576edafdffba565cbfd9fabf5996e88f6.tar.gz";
      sha256 = "sha256-uL+VwtefSFGHFkQv2/jqwzHQB7WsnK2KZAVAA5dggV8=";
    }) {},
    # Version of the machinecfg packages, not of nixpkgs.
    version ? "unstable",
    tag ? "latest"
}:
let
  meta = {
    description = "MachineCFG is a set of specialized tools designed to bridge the gap between your Inventory Management System (NetBox) and your provisioning stack (Tinkerbell, Flatcar Linux, Talos Linux or Kamaji).";
    homepage = "https://github.com/mgrzybek/machinecfg";
    license = pkgs.lib.licenses.gpl3;
    maintainers = with pkgs.lib.maintainers; [ mgrzybek ];
  };

  # Generates CycloneDX and SPDX SBOMs with syft.
  # Go modules are linked statically, so they are absent from the Nix closure:
  # syft reads them from the build info embedded in the binaries.
  mkSbomFrom = prepare: source: name: pkgs.runCommand "${name}-sbom" {
    nativeBuildInputs = [ pkgs.syft ];
  } ''
    export HOME=$TMPDIR
    export SYFT_CHECK_FOR_APP_UPDATE=false
    mkdir -p $out
    ${prepare}
    # Nix runs builders on a pseudo-terminal, where syft's interactive display
    # exits with status 0 without writing the SBOM: -v selects plain logs.
    syft scan ${source} -v \
      --source-name ${name} --source-version ${version} \
      -o cyclonedx-json=$out/${name}.cdx.json \
      -o spdx-json=$out/${name}.spdx.json

    # Fail rather than publish an SBOM without the Go modules.
    grep -q 'pkg:golang/stdlib@' $out/${name}.cdx.json
    grep -q 'pkg:golang/stdlib@' $out/${name}.spdx.json
  '';

  mkSbom = name: pkg: mkSbomFrom "" "dir:${pkg}" name;
  mkOciSbom = name: image:
    mkSbomFrom "gunzip -c ${image} > image.tar" "docker-archive:image.tar" name;

  # Generates a Helm package
  mkHelm = name: version: pkgs.stdenv.mkDerivation {
    pname = "${name}-helm";
    version = version;

    src = ./charts;

    nativeBuildInputs = [ pkgs.kubernetes-helm ];

    installPhase = ''
      helm package ${name} --destination $out
    '';
  };


  machinecfg-package = pkgs.buildGoModule {
    pname = "machinecfg";
    version = "${version}";
    meta = meta;

    src = pkgs.lib.cleanSource ./.;

    subPackages = [ "cli/machinecfg" ];

    # Static binary, stripped for minimal image size.
    env.CGO_ENABLED = "0";
    ldflags = [ "-s" "-w" ];

    vendorHash = "sha256-1N/Tvj4VUhpFK+hZCKi30xk2CoGHkpF40Pt5b3nxQq0=";
  };

  machinecfg-controller-kubernetes-updater-package = pkgs.buildGoModule {
    pname = "machinecfg-controller-kubernetes-updater";
    version = "${version}";
    src = pkgs.lib.cleanSource ./.;
    meta = meta;

    subPackages = [ "controllers/controller-kubernetes-updater" ];

    # Static binary, stripped for minimal image size.
    env.CGO_ENABLED = "0";
    ldflags = [ "-s" "-w" ];

    vendorHash = "sha256-1N/Tvj4VUhpFK+hZCKi30xk2CoGHkpF40Pt5b3nxQq0=";
  };

  seed-authentik-package = pkgs.buildGoModule {
    pname = "seed-authentik";
    version = "${version}";
    src = pkgs.lib.cleanSource ./.;
    meta = meta;

    subPackages = [ "tooling/seed-authentik" ];

    env.CGO_ENABLED = "0";
    ldflags = [ "-s" "-w" ];

    vendorHash = "sha256-1N/Tvj4VUhpFK+hZCKi30xk2CoGHkpF40Pt5b3nxQq0=";
  };

  seed-netbox-package = pkgs.buildGoModule {
    pname = "seed-netbox";
    version = "${version}";
    src = pkgs.lib.cleanSource ./.;
    meta = meta;

    subPackages = [ "tooling/seed-netbox" ];

    env.CGO_ENABLED = "0";
    ldflags = [ "-s" "-w" ];

    vendorHash = "sha256-1N/Tvj4VUhpFK+hZCKi30xk2CoGHkpF40Pt5b3nxQq0=";
  };

  machinecfg-controller-netbox-updater-package = pkgs.buildGoModule {
    pname = "machinecfg-controller-netbox-updater";
    version = "${version}";
    src = pkgs.lib.cleanSource ./.;
    meta = meta;

    subPackages = [ "controllers/controller-netbox-updater" ];

    # Static binary, stripped for minimal image size.
    env.CGO_ENABLED = "0";
    ldflags = [ "-s" "-w" ];

    vendorHash = "sha256-1N/Tvj4VUhpFK+hZCKi30xk2CoGHkpF40Pt5b3nxQq0=";
  };
in rec {
  machinecfg-oci = pkgs.dockerTools.buildImage {
    name = "machinecfg";
    tag = "${tag}";

    copyToRoot = pkgs.buildEnv {
      name = "image-root-copy";
      paths = [
        machinecfg-package
      ];
    };

    config = {
      Cmd = [ "/bin/machinecfg" ];
      User = "1000:1000";
    };
  };

  machinecfg-controller-netbox-updater-oci = pkgs.dockerTools.buildImage {
    name = "machinecfg-controller-netbox-updater";
    tag = "${tag}";

    copyToRoot = pkgs.buildEnv {
      name = "image-root-copy";
      paths = [
        machinecfg-controller-netbox-updater-package
      ];
    };

    config = {
      Cmd = [ "/bin/controller-netbox-updater" ];
      User = "1000:1000";
    };
  };

  machinecfg-controller-kubernetes-updater-oci = pkgs.dockerTools.buildImage {
    name = "machinecfg-controller-kubernetes-updater";
    tag = "${tag}";

    copyToRoot = pkgs.buildEnv {
      name = "image-root-copy";
      paths = [ machinecfg-controller-kubernetes-updater-package ];
    };

    config = {
      Cmd = [ "/bin/controller-kubernetes-updater" ];
      User = "1000:1000";
    };
  };

  # SBOMs: binaries
  machinecfg-sbom = mkSbom "machinecfg" machinecfg-package;
  machinecfg-controller-netbox-updater-sbom = mkSbom "machinecfg-controller-netbox-updater" machinecfg-controller-netbox-updater-package;
  machinecfg-controller-kubernetes-updater-sbom = mkSbom "machinecfg-controller-kubernetes-updater" machinecfg-controller-kubernetes-updater-package;

  # SBOMs: oci images
  machinecfg-oci-sbom = mkOciSbom "machinecfg-oci" machinecfg-oci;
  machinecfg-controller-netbox-updater-oci-sbom = mkOciSbom "machinecfg-controller-netbox-updater-oci" machinecfg-controller-netbox-updater-oci;
  machinecfg-controller-kubernetes-updater-oci-sbom = mkOciSbom "machinecfg-controller-kubernetes-updater-oci" machinecfg-controller-kubernetes-updater-oci;

  # Helm charts
  machinecfg-controller-netbox-updater-helm = mkHelm "machinecfg-controller-netbox-updater" "0.1.0";
  machinecfg-controller-kubernetes-updater-helm = mkHelm "machinecfg-controller-kubernetes-updater" "0.1.0";

  # Tooling binaries
  seed-authentik = seed-authentik-package;
  seed-netbox = seed-netbox-package;

  # SBOMs: tooling binaries
  seed-authentik-sbom = mkSbom "seed-authentik" seed-authentik-package;
  seed-netbox-sbom = mkSbom "seed-netbox" seed-netbox-package;
}
