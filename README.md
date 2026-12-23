# Ghoti.io

These instructions are for cloning, compiling, updating, and rendering documentation for the [Ghoti.io](https://github.com/Ghoti-io) family of libraries.

Each library is in its own repository.  This set of instructions, then, is to make it easier to work with all of them.

## Project Structure

When everything is checked out, the project tree looks like this:

```
<parent>/
  suite/     this repository
  libs/      cloned by ./suite/clone.sh
  docs/      written by ./suite/docs.sh
  .local/    the default install prefix
```

By convention, `<parent>` will be named `ghoti.io`.

The parent directory will hold `suite/` (which coordinates all of the libraries), `libs/` (which holds all of the actual libraries), and `docs/` (to hold the generated documentation).  Compiling and installation will go into `.local/` by default, but the libraries can also be installed globally (see below).

## Clone

If building from source (or developing), you need to have a convenient way to get all of the libraries from their respective repos.  I tried to make it easy.

Make a parent directory and clone this repository into it. `ghoti.io` is the name of the parent directory.

```bash
mkdir ghoti.io
cd ghoti.io
git clone https://github.com/Ghoti-io/suite.git
cd suite
./clone.sh
```

Inside the `suite/` directory, `libraries.txt` is the list of libraries: name, remote, branch, and dependencies, in build order.  A repository that is already in `../libs` is left alone.  `./clone.sh` says so, and says to run `./pull.sh`, which fetches each one and fast-forwards `master`.

```bash
./pull.sh
```

If you only want the script to fetch and list the commits that **would be** fast-forwarded (but not actually applied), then run `./pull.sh -n` instead.

## Build And Install

A bare `./install.sh` builds the `ghoti-build:gcc16` image (an unchanged container file is cached), then compiles and installs inside it.  The image is GCC 16.2.0 from the official image, with the tools the libraries need pinned in the container file.  The parent directory is mounted at its own path, so the install prefix means the same thing inside the container and out (the `.pc` files and rpaths it writes work on the host), and it is still there after the container exits.  Podman is used when it is installed, otherwise Docker.  One of the two is required.  The script does not compile on the host when both are missing.  An absolute prefix has to live under the parent directory, so the container can write it.

```bash
./install.sh
```

`./images.sh` lists the local images this suite built: each repository whose last component starts with `ghoti-`.  `./images.sh --apply` removes those references.  Stock names such as `debian`, `gcc`, `perl`, `node`, and `python` are left.  A fixed string after `--apply` narrows the set (`./images.sh --apply ghoti-docs`) and cannot select a name outside that prefix.

```bash
./images.sh
./images.sh --apply
```

`--no-container` is the host-compiler exception.  It does not build the image.  A host build needs a compiler and the packages some libraries and tests look for.  CJelly needs Vulkan and X11.  The tests need GoogleTest.  Chron's optional format check looks for ICU; none of the libraries link it.

```bash
sudo apt install build-essential pkgconf libgtest-dev bison flex libicu-dev \
                 libvulkan-dev libx11-dev mesa-vulkan-drivers glslang-tools xxd
./install.sh --no-container
```

### Local/Development Installation

The default install is the sibling `.local/` directory.  This method does not need root, and it does not run `ldconfig`.

```bash
./install.sh
```

To test as well, add `--test`. Each library's `make test` then runs once every library is installed, because a library's tests can need one that comes after it (regex's need text). Data the tests measure against, which is fetched and never committed, is fetched first by each library's `tools/*/fetch.sh`. `--test=runtime-core,lang-tang` tests only the libraries named (every library is still built and installed). A failure stops the run and names the log, `.bootstrap-<library>.log` in the parent directory.

lang-ecmascript has a gate, `make test-torture`, that runs its suites against a heap that moves every object at every collection, which only a runtime-heap built with `RELOCATE=yes` does. The gate is part of lang-ecmascript's `make test-full`, not of its `make test`, so `install.sh --test` does not run it. It needs `RELOCATE_PREFIX`, the prefix of such a heap, and without it fails, never skips. When `--test` selects lang-ecmascript, `install.sh` builds that heap for you: a second runtime-heap with `RELOCATE=yes`, right after the first, against the main prefix. It installs under the same names as the normal one, so it goes into a prefix of its own beside it: the main prefix with `.relocate` appended (`.local.relocate/` by default, and `.local.relocate/` in the parent directory under `--global`). Pass that directory as `RELOCATE_PREFIX` to `make test-full`. `uninstall` removes it too. lang-tang's own relocation arm (`make test-relocate`) is not run by `install.sh`: it needs every dependency installed beside the relocating heap, and lang-tang's `make test` says plainly that it did not run.

`defiant-storage-postgres` builds in the image (libpq comes with its compiler's base image) but its tests need a Postgres server, which `install.sh` does not start: under `--test` its programs stop, naming the fix. Add `GDEFSPG_TEST_SKIP_SERVER=1` to the command line to skip that arm (it is then reported as `SKIPPED: postgres`, never as passed) and run it on its own through that library's `tools/pg-test.sh`, which starts a throwaway server (its `documentation/postgres.md`).

```bash
./install.sh --test
```

If creating a debug build, then use the appropriate command line option.

```bash
./install.sh BUILD=debug
```

### Global Installation

`--global` compiles in the same image and installs into the host `/usr/local`.  After the container exits, the host runs `ldconfig`.  Rootless Podman cannot write that prefix, so this run is the one that asks for privilege.  The libraries are on the host, not only inside the container.

```bash
./install.sh --global
```

### Uninstall

Uninstall runs on the host.  It does not build or start the image.  It walks the same list from the last library back to the first, and uses the same flag.  `uninstall --global` removes the host `/usr/local` install.

```bash
./install.sh uninstall
./install.sh uninstall --global
```

## Use A Library In Your Program

The compiler has to be told where the libraries are, and `pkg-config` does that for you.  Each library's package is named `ghoti.io-<library>-0`: `ghoti.io-cutil-0`, `ghoti.io-text-0`, and so on.  The one exception is `ctang`, which is `ghoti.io-tang-0`.  The `0` is the library's major version.

You only name the libraries that your program uses directly.

### After A Global Install

Nothing needs to be set up:

```bash
cc -o my_program my_program.c $(pkg-config --cflags --libs ghoti.io-cutil-0)
./my_program
```

### After A Local Install

The libraries are in `.local/`, where the system does not look on its own.  `pkg-config` has to be told where to find them, and so does your program, or it will compile and then stop with `cannot open shared object file` when you run it.  Change the first line to wherever your `.local/` is:

```bash
GHOTI="$HOME/ghoti.io/.local"
export PKG_CONFIG_PATH="$GHOTI/share/pkgconfig"
cc -o my_program my_program.c $(pkg-config --cflags --libs ghoti.io-cutil-0) -Wl,-rpath,"$GHOTI/lib/ghoti.io"
./my_program
```

The `-Wl,-rpath` part records the location of the libraries inside your program.

## Manual

The manual is built in a container, so the documentation toolchain does not have to be installed on the host.  The image is `ghoti-docs:doxygen-1.9.8`.  It has Doxygen 1.9.8, Graphviz, cloc, and Python.  The image is rebuilt from the container file on each run; an unchanged file is cached.

```bash
./docs.sh
```

Either Podman or Docker must be installed.  `./docs.sh --no-container` is the host-toolchain exception: it runs the Doxygen and cloc already installed on the host, and it does not start a container.

Line counts, version pins, and each library's version are read from the library source.  The test totals are filled in once a library has been built; a library that has not been built shows a dash.

To rebuild the image after the container file changes:

```bash
podman build -t ghoti-docs:doxygen-1.9.8 -f Containerfile .
# or: docker build -t ghoti-docs:doxygen-1.9.8 -f Containerfile .
```

## License

LGPL-3.0-only, the same as the libraries. See `COPYING` and `COPYING.LESSER`.

Patches are not being accepted at this time. See `CONTRIBUTING.md`.
