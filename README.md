![BlackParrot Logo](docs/bp_logo.png)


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
        |---Makefile                        # all build, smoke test and maintenance targets
        |---patches                         # local changes to tools, as git format-patch files
        |---test                            # small inputs for the smoke tests
        |---docker
            |---Dockerfile.ubuntu26.04      # Dockerfile for Ubuntu 26.04 LTS
            |---Dockerfile.rhel10           # Dockerfile for RHEL 10 (AlmaLinux 10 base)
            |---Makefile                    # runs the images with this repo mounted, as you
            |---requirements.txt            # pinned python requirements for docker images


## Testing

Tests are make targets, and CI runs the same targets:

    make smoke;           # runs every smoke test
    make smoke.verilator; # runs one tool on the inputs in test/
    make canary;          # builds BlackParrot with the installed tools and runs its demo program

Each smoke test does real work on a small input in test/: Verilator builds and runs a self-checking bench, yosys synthesizes it through `read_slang`, Surelog elaborates it to UHDM, axe checks a memory trace against two models, bsg_sv2v runs its Python stage on a GTECH netlist (the DC step needs a license), and bsg_fakeram generates an SRAM.
CI runs each tool's smoke test right after building it.

The canary clones BlackParrot (`BP_REF`, default `master`; `BP_URL` picks the repo), builds its libraries and a Verilator model of `e_bp_default_cfg`, and runs the demo program.
CI runs it against the packaged tools, so a tool bump that breaks BlackParrot fails CI.

To reproduce CI exactly, run these targets inside a platform image (see Docker Containerization below), or run the whole GitHub Actions workflow locally with [act](https://github.com/nektos/act).

## Updating Tools

`make bump.<tool>` moves a tool's submodule to its newest upstream release (`vX.Y` or `vX.Y.Z` tags) and stages it.
Tools that don't tag releases (axe, bsg_sv2v, bsg_fakeram) follow their upstream default branch.
It never moves a submodule backwards, so a pin past the latest release (for example, an upstream fix) stays until a newer release contains it.

Every Monday the Bump tools workflow (.github/workflows/bump.yml) runs `make bump.<tool>` for each tool and opens or updates one PR per tool on branch `bump/<tool>`.
CI on that PR builds and smoke tests the tool and runs the BlackParrot canary.
To enable auto-merge for those PRs, first require the `ci-ok` check on master (it passes only when every CI job passed), then set the repository variable `BUMP_AUTOMERGE=true`.

Failures nobody would otherwise see become issues labeled `ci-alert` (.github/workflows/alert.yml): CI, macOS or the bump workflow failing on master, and CI failing on a `bump/<tool>` branch.
Each issue gets a comment on every further failure and closes itself when the next run passes, so the open `ci-alert` issues are the list of things that need a person.
Dependabot keeps the GitHub Actions versions, the base image digests and the pinned Python packages in docker/requirements.txt current with weekly PRs.

## Important Flags

Most variables have sensible defaults.
However, you may find these useful to override.

    BP_WORK_DIR     ?= ./work      ; # intermediate build directory
    BP_INSTALL_DIR  ?= ./install   ; # installation directory (<superproject>/install when this repo is a submodule)
    JOBS            ?= $(nproc)    ; # parallel jobs for each tool build
    BP_REF          ?= master      ; # BlackParrot branch or tag for the canary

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

## macOS

The tools also build natively on macOS (Apple Silicon) with Homebrew; .github/workflows/macos.yml is the reference for the dependencies and paths.
In short: `brew install make autoconf automake bison flex help2man ccache cmake ninja pkg-config readline libffi tcl-tk icarus-verilog gnu-sed`, a JDK for Surelog, then use `gmake` (Apple's make is too old) with Homebrew's GNU sed, bison and flex first on `PATH`.
macOS support is best effort: the macOS workflow runs on every PR but isn't a required check.
The Linux images also run on macOS through Docker Desktop (`make -C docker shell`), emulated on Apple Silicon.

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

## PRs

We will gratefully accept PRs for:
  - Tool version bumps
  - New OS support through Dockerfiles (along with necessary Makefile changes)
  - CI enhancements

## CI Packaging

Every merge to master that passes CI is published as a [GitHub release](https://github.com/black-parrot/black-parrot-tools/releases) named `<date>-<commit>`, with one tarball per platform and the tool versions in its notes.
The newest 10 of these releases are kept.
The newest is always at a stable URL:

    curl -LO https://github.com/black-parrot/black-parrot-tools/releases/latest/download/tools-ubuntu26.04.tar.gz

The tarballs unpack into an install directory (`bin/`, `share/`, ...).
Some tools, such as Verilator, embed their install path, so use them from the path CI built them at or rebuild locally.
These releases are experimental and there is no guarantee they will work on your machine, especially across OS differences.
Each CI run also uploads the same tarballs as `tools-<platform>` workflow artifacts.

`make versions` prints what each tool is pinned to.
Dependabot keeps the Actions versions and the base image digests current; tool versions are bumped by the Bump tools workflow (see Updating Tools).
