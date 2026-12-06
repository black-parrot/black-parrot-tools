![BlackParrot Logo](docs/bp_logo.png)

[![CI](https://github.com/black-parrot/black-parrot-tools/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/black-parrot/black-parrot-tools/actions/workflows/ci.yml?query=branch%3Amaster)
[![macOS](https://github.com/black-parrot/black-parrot-tools/actions/workflows/macos.yml/badge.svg?branch=master)](https://github.com/black-parrot/black-parrot-tools/actions/workflows/macos.yml?query=branch%3Amaster)
[![Bump tools](https://github.com/black-parrot/black-parrot-tools/actions/workflows/bump.yml/badge.svg?branch=master)](https://github.com/black-parrot/black-parrot-tools/actions/workflows/bump.yml?query=branch%3Amaster)
[![Release](https://img.shields.io/github/v/release/black-parrot/black-parrot-tools?sort=date&display_name=tag)](https://github.com/black-parrot/black-parrot-tools/releases/latest)


# BlackParrot Tools Repository

This is a wrapper repo for tools used to run evaluations for [BlackParrot](https://github.com/black-parrot/black-parrot). 
Generally, this repo is included as part of a complete simulation environment.
However, the tools can be built directly here as well.
For most users, the following makefile targets will be the most useful:


    make tools_lite;     # minimal set of simulation tools
    make tools;          # standard tools
    make tools_bsg;      # additional tools for BSG users


Other useful targets (`make help` lists them all):


    make checkout;          # checks out every tool submodule
    make clean;             # removes the work and install directories

Each tool also has its own targets. Builds only run when needed: a tool rebuilds when its submodule moves or one of its patches changes.
For example, for [Verilator](https://github.com/verilator/verilator):


    make build.verilator;    # checks out the submodule and builds verilator if needed
    make rebuild.verilator;  # forces a rebuild
    make clean.verilator;    # removes its work directory and build stamp


## Patches

Local changes to a tool live in `patches/<tool>/` as `git format-patch` files.
A patched tool builds from a scratch clone in `work/<tool>/src`, where the patches are applied with `git am --3way`.
Submodule checkouts are never modified.
If a patch stops applying after a submodule bump, the build fails and names it.
To fix it, resolve the conflict in `work/<tool>/src`, finish with `git am --continue`, and regenerate the patches with `git format-patch`.


## Repository Structure

Submodules are omitted; explore them by following their hyperlinks.

    +---black-parrot-tools
        |---.github
            |---workflows
                |---ci.yml                  # GitHub Actions pipeline: images, tool builds, smoke tests, canary
                |---bump.yml                # weekly tool bump PRs
                |---macos.yml               # best-effort native macOS builds
                |---alert.yml               # opens/closes issues for failures on master and bump PRs
            |---dependabot.yml              # weekly Actions, base image and Python updates
        |---Makefile                        # build targets (includes ci/ci.mk)
        |---patches                         # local changes to tools, as git format-patch files
        |---ci                              # CI targets (ci.mk: smoke tests, canary, bump) and smoke test inputs
        |---docker
            |---Dockerfile.ubuntu26.04      # Dockerfile for Ubuntu 26.04 LTS
            |---Dockerfile.rhel10           # Dockerfile for RHEL 10 (AlmaLinux 10 base)
            |---Makefile                    # runs the images with this repo mounted, as you
            |---requirements.txt            # pinned python requirements for docker images
            |---Brewfile                    # Homebrew packages for native macOS builds


## Testing

Tests are make targets, and CI runs the same targets:

    make smoke;           # runs every smoke test
    make smoke.verilator; # runs one tool on the inputs in ci/
    make canary;          # builds BlackParrot with the installed tools and runs its demo program

Each smoke test does real work on a small input in ci/: Verilator builds and runs a self-checking bench, yosys synthesizes it through `read_slang`, Surelog elaborates it to UHDM, axe checks a memory trace against two models, bsg_sv2v runs its Python stage on a GTECH netlist (the DC step needs a license), and bsg_fakeram generates an SRAM.
CI runs each tool's smoke test right after building it.

The canary clones BlackParrot (`BP_REF`, default `master`; `BP_URL` picks the repo), builds its libraries and a Verilator model of `e_bp_default_cfg`, and runs the demo program.
CI runs it against the packaged tools, so a tool bump that breaks BlackParrot fails CI.

To reproduce CI exactly, run these targets inside a platform image (see Docker Containerization below), or run the whole GitHub Actions workflow locally with [act](https://github.com/nektos/act).

## Docker Containerization

We provide Dockerfiles in docker/ to (mostly) match our internal build environments.
For performance, it is best to run natively if possible.
However, these are considered "self-documenting" examples of how to build these environments from scratch.
CI builds and tests inside these same images, and `make -C docker` runs them locally the same way.
The repo is mounted at its own path and the container runs as you (`--user $(id -u):$(id -g)`, or `--userns=keep-id` with podman), so files it writes are yours and absolute paths match inside and outside the container.

    make -C docker shell;                     # shell in the ubuntu26.04 image
    make -C docker shell PLATFORM=rhel10;     # shell in the rhel10 image
    make -C docker run CMD="make tools";      # runs one command, as CI does
    make -C docker build;                     # builds the image from docker/Dockerfile.$PLATFORM
    make -C docker pull;                      # pulls the image CI published from master

`DOCKER=podman` uses podman, and `DOCKER_ARGS` passes extra `docker run` arguments (for example, `DOCKER_ARGS="-v /gro/cad:/cad"`).
When this repo is a submodule, the meta-repo is mounted, since installs go there.

## macOS (Homebrew)

docker/Brewfile is the macOS counterpart of the Dockerfiles: it lists the Homebrew packages the tools need to build natively on macOS (Apple Silicon).
On macOS the Makefile puts Homebrew's bison, flex, openjdk, readline, libffi and tcl-tk first on the search paths, since Apple's versions are too old or missing.
Use `gmake`, Homebrew's GNU make, because Apple's make (3.81) is too old.
CI builds and smoke tests every tool this way on every PR (.github/workflows/macos.yml), as a best-effort check that doesn't block merging.

    brew bundle --file docker/Brewfile;              # installs the dependencies
    python3 -m venv venv && venv/bin/pip install -r docker/requirements.txt && export PATH=$PWD/venv/bin:$PATH
    gmake tools;                                     # builds natively

## Issues

For maintenance tractability we provide very limited support for this repository.
Please triage build problems to see if they are with this repo or the tools themselves.
Most often, issues with building individual tools should be reported in their respective upstream repository.
Any issues reported with this repo should be reproducible by at least one of the provided Docker containers.
Issue categories we appreciate:
  - Makefile bugs / incompatibilities
  - Dockerfile bugs / incompatibilities
  - OS-specific build tweaks
  - Upstream links breaking

## CI Packaging

Every merge to master that passes CI is published as a [GitHub release](https://github.com/black-parrot/black-parrot-tools/releases) named `<date>-<commit>`, with one tarball per platform and the tool versions in its notes.
The newest 10 of these releases are kept.
The newest is always at a stable URL for each platform:

    curl -LO https://github.com/black-parrot/black-parrot-tools/releases/latest/download/tools-ubuntu26.04.tar.gz
    curl -LO https://github.com/black-parrot/black-parrot-tools/releases/latest/download/tools-rhel10.tar.gz

Each release's notes also link that release's tarball for each platform.

The tarballs unpack into an install directory (`bin/`, `share/`, ...).
Some tools, such as Verilator, embed their install path, so use them from the path CI built them at or rebuild locally.
These releases are experimental and there is no guarantee they will work on your machine, especially across OS differences.
Each CI run, including on PRs, also uploads the same tarballs as `tools-<platform>` workflow artifacts and links each one from the run's summary page.

`make versions` prints what each tool is pinned to.
Tool versions are bumped weekly by the Bump tools workflow (`make bump.<tool>`), and Dependabot keeps the Actions versions, base image digests and Python packages current.
