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


## Logic Equivalence Checking

These tools prove that a refactor didn't change what a module does.
BlackParrot's `make lec` runs them on a module at a git ref and in your working tree.

  - [EQY](https://github.com/YosysHQ/eqy) and [SBY](https://github.com/YosysHQ/sby) run on Yosys. They are part of `make tools` and the release tarballs, and CI checks that they pass a good refactor and reject a broken one.
  - [Kepler-Formal](https://github.com/keplertech/kepler-formal) does sequential equivalence checking and doesn't depend on register names. `make tools_bsg` builds it: CI doesn't build or test it, it isn't in the release tarballs, and it is bumped by hand (`make bump.kepler-formal`).

EQY's plugins only load into the Yosys they were compiled with, so a Yosys bump rebuilds EQY.

Kepler-Formal, and so `make tools_bsg`, needs Boost, Cap'n Proto and TBB. The Docker images have them. For a native build:

    apt install libboost-dev capnproto libcapnp-dev libtbb-dev;         # Ubuntu
    dnf install boost-devel capnproto capnproto-devel tbb-devel;        # RHEL (needs CRB)
    brew install boost capnp tbb;                                       # macOS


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
                |---release.yml             # publishes each passing master commit as a release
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
It also adds Homebrew's include and lib directories to `CPATH` and `LIBRARY_PATH`, because Verilator models built with FST tracing need lz4; to build traced models outside the Makefile, add `$(brew --prefix)/include` to `CPATH` and `$(brew --prefix)/lib` to `LIBRARY_PATH` yourself.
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
The macOS tarball (Apple Silicon) is included when the macOS build passes for that commit; a macOS failure doesn't hold back the release, but only releases with every platform are marked Latest.
The newest 10 of these releases are kept.
The newest complete release is always at a stable URL for each platform:

    curl -LO https://github.com/black-parrot/black-parrot-tools/releases/latest/download/tools-ubuntu26.04.tar.gz
    curl -LO https://github.com/black-parrot/black-parrot-tools/releases/latest/download/tools-rhel10.tar.gz
    curl -LO https://github.com/black-parrot/black-parrot-tools/releases/latest/download/tools-macos-arm64.tar.gz

Each release's notes also link that release's tarball for each platform.

The tarballs unpack into an install directory (`bin/`, `share/`, ...).
Some tools, such as Verilator, embed their install path, so use them from the path CI built them at or rebuild locally.
These releases are experimental and there is no guarantee they will work on your machine, especially across OS differences.
The macOS tools link against Homebrew libraries, so install docker/Brewfile first (see macOS above); the binaries are unsigned, so if a browser download is quarantined, clear it with `xattr -dr com.apple.quarantine`.
Each CI run, including on PRs, also uploads the same tarballs as `tools-<platform>` workflow artifacts and links each one from the run's summary page.

CI caches each tool's build under a hash of its submodule commit, its patches, the Makefile and the image's Dockerfile (the Brewfile on macOS), plus the month.
A run therefore rebuilds only the tools whose inputs changed (a bump PR rebuilds just the bumped tool), and every tool at least monthly.
Cached tools are still smoke tested in every run, and the package and canary use all of them.
To force a full rebuild, run the CI or macOS workflow manually with `rebuild_tools` checked.

`make versions` prints what each tool is pinned to.
Tool versions are bumped weekly by the Bump tools workflow (`make bump.<tool>`), and Dependabot keeps the Actions versions, base image digests and Python packages current.
