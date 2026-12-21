# devcontainer-setup

A template and an installer for a sandboxed Claude Code devcontainer. Running
`init.sh` against a project stamps in a `.devcontainer/`, a bind-mounted home for
Claude Code's state, a baseline `~/.claude/` configuration, the project-level
skills in `project_dot_claude/skills/` and a `docs/invariants.md`. 

## What the container provides

- Claude Code runs as the native binary under the `node` user on a `node:20`
  image with Python 3.14, `uv`, zsh, `gh`, `git-delta`, and Chromium's headless
  shell with its libraries, baked in so Playwright can take screenshots behind
  the firewall.
- An egress firewall (`init-firewall.sh`) drops everything except GitHub, npm,
  PyPI, Anthropic, the VS Code marketplace, outbound SSH, and any hosts the
  project adds. The
  `firewall-deferred` Feature launches it from PID 1, and it waits for
  post-create and for VS Code's extension installs to settle before locking
  down, because both need hosts the allowlist cannot carry. The container has
  open egress until then.
- The jCodeMunch MCP server is installed into the image by the
  `jcodemunch-watch` Feature and registered, configured and indexed by
  `post-create.sh`. The same Feature starts a file watcher from PID 1 so the
  index follows git and shell edits, not only Claude's Edit and Write tools.
  The template leaves out jCodeMunch's policy block and steering hooks, to keep
  `CLAUDE.md` short, and `CLAUDE.md` carries a two-sentence rule instead.
- State survives rebuilds. `~/.claude` and the shell history are bind mounts of
  `devcontainer-state/` in the project, which `init.sh` adds to the project's
  `.gitignore`.
- `post-create.sh` builds a `.venv` in every container, whatever its tech
  stacks, because `devcontainer.json` points VS Code's Python extension at it.
  It installs `requirements.txt` or `pyproject.toml` into it when either
  exists. `init.sh` adds `.venv/` to the project's `.gitignore`.
- The image has two layers, or three with tech stacks. The template's
  `Dockerfile` is a base image that every project on the same template version
  shares. A project's tech stacks, such as Kotlin or Android, are built into a
  stacks image that every project with the same stacks shares; see
  [Tech stacks](#tech-stacks). Each project then adds its own layer in
  `.devcontainer/project-specific/Dockerfile`; see
  [Extending the image for one project](#extending-the-image-for-one-project).

## Layout

| In the template | Lands at |
|---|---|
| `dot_devcontainer/` | `<project>/.devcontainer/` |
| `home_dot_claude/` | `<project>/devcontainer-state/claude/.claude/`, mounted as `/home/node/.claude` |
| `project_dot_claude/` | `<project>/.claude/` |
| `project_docs/` | `<project>/docs/` |
| `conf.sh` | `<project>/.devcontainer/conf.sh` |
| `stacks/` | The project's chosen stacks, combined into `<project>/.devcontainer/stacks/` |

`conf.sh` holds the template's settings as bash assignments. They are
`BASE_IMAGE_VERSION`, the version of the shared base image, and the firewall's
`FIREWALL_ALLOWED_DOMAINS` and `FIREWALL_ALLOW_ALL`. A project adds to them in
`.devcontainer/project-specific/conf.sh`; see
[Opening the firewall for one project](#opening-the-firewall-for-one-project).
A project adds to `devcontainer.json` in
`.devcontainer/project-specific/devcontainer.overlay.json`; see
[Adding to devcontainer.json for one project](#adding-to-devcontainerjson-for-one-project).

`home_dot_claude/` carries the global `CLAUDE.md`, `settings.json`, the
`memory-gate.py` hook that turns auto-memory writes into a permission prompt,
`statusline-context.py`, `rules/safety.md` and `rules/invariants.md`, the global
invariants (G1 to G3) that every session loads.

## Usage

```
init.sh [--reset] [--reset-memory] [--reset-tech-stacks] [--STACK ...] TARGET_PROJECT_DIR
```

It needs bash and either `jq` or `python3` on the machine it runs on, which
write its JSON files. It uses `jq` when both are installed, and it stops before
writing anything when neither is. The two versions of the JSON steps are
`funcs_jq.sh` and `funcs_python.sh`, and they must be kept alike. `--help`
needs neither tool.

`init.sh --help` lists the tech stacks the template offers, each as a flag such
as `--kotlin`. Beside each stack it shows every stack that stack implies, marks
the build tools, and names the build tool a language stack defaults to, as in
`--kotlin  (implies --jvm; defaults to --gradle)`. See
[Tech stacks](#tech-stacks).

`clean-images.sh PROJECT_DIR`, also at the template's root, makes a project's
next plain "Rebuild Container" build everything without cache; see
[Rebuilding from scratch](#rebuilding-from-scratch).

Run `init.sh` from the host before the first container build, and again from
inside the container after pulling a newer template. Which files it touches
depends on who owns them.

- The template owns everything in `.devcontainer/` except `devcontainer.json`
  and `project-specific/`, including the copy of `conf.sh`, plus
  `CLAUDE.md`, the statusline, hooks and rules under `~/.claude/`, and
  overwrites them on every run. Change those files here and re-run `init.sh`;
  a change made only in the project is lost on the next run.
- `devcontainer.json` and each of the template's project skills are seeded when
  missing and replaced only by `--reset`, which replaces a skill's whole
  directory. A skill the project added itself is never touched. A project that
  has put anything in its overlay, `devcontainer.overlay.json`, or whose tech
  stacks add to `devcontainer.json`, is the exception for `devcontainer.json`:
  there the file is generated on every run; see
  [Adding to devcontainer.json for one project](#adding-to-devcontainerjson-for-one-project)
  and [Tech stacks](#tech-stacks).
- `.devcontainer/project-specific/`, which holds a `Dockerfile`, a `conf.sh` and
  a `devcontainer.overlay.json`, is seeded file by file when missing and never
  overwritten, not even by `--reset`, because it holds the project's own layer
  of the image, its own settings and its own additions to `devcontainer.json`.
- The home `settings.json` is merged on every run: template keys win, and the
  choices Claude Code writes itself, such as model and effort, survive. The
  project copy is seeded when missing and merged on `--reset`.
- `docs/invariants.md` is never overwritten, not even by `--reset`. Once seeded
  it belongs to the project and holds only that project's rules; the global
  rules are `rules/invariants.md`.
- `--reset-memory` wipes Claude's auto-memory under `~/.claude/projects/*/memory`.
  It does not imply `--reset`.
- `.devcontainer/stacks/` is generated from the project's tech stacks on every
  run, and `project-specific/tech-stacks`, the list of those stacks, survives
  `--reset`; see [Tech stacks](#tech-stacks).

When `jcodemunch-mcp` is on `PATH`, which is only the case inside a container,
`init.sh` also re-runs its installer so its hooks, skill and MCP registration
are laid back over the fresh baseline. On a host that step is
skipped, and `post-create.sh` does it at container creation.

The scripts carry their reasoning in comments. Read them before changing the
startup order, the firewall mode or where the watcher is launched; each has
been wrong before in a way that was measured and written down there.

## Tech stacks

A tech stack sets a project up for a language or a kind of program, such as
Kotlin, a desktop GUI or Android. Each directory in the template's `stacks/` is
one stack, and its name is the flag that asks for it.

| Flag | What it adds |
|---|---|
| `--jvm` | Eclipse Temurin's JDK 21, `JAVA_HOME`, and Maven Central in the firewall |
| `--gradle` | A build tool: the JVM stack, Gradle's wrapper seeded into the project when it has none, Gradle's user home kept in the workspace, Gradle's hosts in the firewall, and Gradle's output in `.gitignore` |
| `--maven` | A build tool: the JVM stack, Apache Maven 3.9.16 as the `mvn` command, its local repository kept in the workspace, and `target/` and `.m2/` in `.gitignore` |
| `--java` | The JVM stack and the Java extension pack, with Maven as its default build tool |
| `--kotlin` | The JVM stack, JetBrains' Kotlin extension, Gradle as its default build tool, and Google's IPv4 ranges in the firewall, because Compose for desktop needs AndroidX artifacts from Google's Maven repository |
| `--gui` | The libraries a desktop window needs over VS Code's forwarded X connection, and Skia's software renderer |
| `--audio` | Sound through the host's PulseAudio server, with ALSA pointed at it and the server's socket mounted |
| `--android` | The Gradle stack, the Android SDK with platform 36 and build tools 36.0.0, and Google's IPv4 ranges in the firewall |
| `--python` | Nothing, because the base image already covers Python, so that `--python` can be named beside other stacks |

A stack can require others, and asking for it brings them in. `stacks/README.md`
describes what a stack directory may hold.

### Build tools

Each language has a default build tool, which is added unless a build tool is
named. Naming one overrides the default, and more than one may be named.

| Flags | Build tools |
|---|---|
| `--java` | Maven |
| `--java --gradle` | Gradle |
| `--kotlin` | Gradle |
| `--kotlin --maven` | Maven |
| `--java --kotlin` | Gradle, because when two defaults disagree Gradle wins |
| `--android` | Gradle, which Android requires |
| `--android --maven` | Gradle and Maven, both |

### Choosing a project's stacks

A project's stacks are chosen on its first run and then kept. The list is
`.devcontainer/project-specific/tech-stacks`, one requested stack per line, and
it is written on the first run even when it is empty, because an empty list
records the choice of no stacks.

| Situation | Command | Result |
|---|---|---|
| No list of stacks yet | `init.sh --kotlin --gui DIR` | Records `kotlin` and `gui` and builds them, with no reset needed. |
| No list of stacks yet | `init.sh DIR` | Records an empty list, which leaves a Python project. |
| A list recorded | `init.sh DIR` | Rebuilds the recorded stacks as they are. |
| A list recorded | `init.sh --reset DIR` | Resets the seeded files, and the recorded stacks survive. |
| A list recorded, even an empty one | `init.sh --java DIR` | Fails, because changing the stacks needs `--reset --reset-tech-stacks`. |
| Any | `init.sh --reset-tech-stacks DIR` | Fails, because `--reset-tech-stacks` needs `--reset`. |
| A list recorded | `init.sh --reset --reset-tech-stacks DIR` | Resets everything and empties the list, which leaves a Python project. |
| A list recorded | `init.sh --reset --reset-tech-stacks --kotlin --python DIR` | Resets everything and records exactly `kotlin` and `python`. |

A project that already installs a language by hand in its
`project-specific/Dockerfile` should have those steps removed before it is
given the matching stack, or the stack's steps and its own run twice.

### How stacks are built

`init.sh` writes `.devcontainer/stacks/` again on every run, and nothing in it
is edited by hand. It holds:

- `Dockerfile`, the stacks' steps in a fixed order, with each stack after the
  stacks it requires and otherwise in alphabetical order;
- `stacks.conf`, the stacks' firewall settings, which the stacks image bakes in
  as root and which the firewall sources after the template's `conf.sh` and
  before the project's;
- `devcontainer.<stack>.overlay.json` for each stack that adds to
  `devcontainer.json`, laid over the template's copy in stack order and before
  the project's own `devcontainer.overlay.json`;
- `STACKS`, the stacks in that order, and any support files a stack copies into
  the image.

A stack can also seed files into the project's root, as the Gradle stack seeds
the wrapper, Gradle 9.9.3, into a project that has no `gradlew`. A seeded file is
copied only when it is missing, and from then on it is the project's own, so no
later run overwrites it.

`ensure-base-image.sh` builds the stacks image from that `Dockerfile` on top of
the base image, tags it `devcontainer-stacks:<version>-<stacks>`, and points
the project's alias at it, so that `project-specific/Dockerfile` builds on the
stacks. `--rebuild` rebuilds it along with the base image. Each stack's
`gitignore` lines are appended to the project's `.gitignore` when they are
missing.

A stack belongs to the template like the base image does, so bump
`BASE_IMAGE_VERSION` in `conf.sh` whenever a stack changes, or projects keep the
stacks image they already have.

## Extending the image for one project

The container image is built in two layers, so that a project's own packages
never have to go into the template.

1. `devcontainer.json` runs `.devcontainer/ensure-base-image.sh` as its
   `initializeCommand`, on the host, before the container build. The script
   reads `BASE_IMAGE_VERSION` from `.devcontainer/conf.sh` and builds the
   template's `Dockerfile` as `devcontainer-base:<version>`, but only when that
   image does not exist yet. Every project on the same template version shares
   it. The script then tags it `devcontainer-base:project-${devcontainerId}`, an
   alias that belongs to this project alone.
2. `devcontainer.json` then builds `.devcontainer/project-specific/Dockerfile`,
   which starts `FROM` that alias. Its build context is `project-specific/`, so
   a `COPY` there takes paths relative to that directory.

The alias is what lets `devcontainer.json` stay untouched across template
versions. A project on version 1 and a project on version 2 each point their
alias at their own base image, and a container start re-points the alias, so a
project that is stamped with a newer template picks up the new base image on
its next rebuild.

The seeded `project-specific/Dockerfile` adds nothing of its own except its last
step, which copies `project-specific/conf.sh` into the image. A project puts its
system packages, tools and files above that step. The base image ends as the
`node` user, so a step that needs root switches to `USER root` and switches back
to `USER node` before the end.

### Opening the firewall for one project

`.devcontainer/project-specific/conf.sh` holds the project's additions to the
template's settings. To let the container reach more hosts, append them to the
template's list:

```bash
FIREWALL_ALLOWED_DOMAINS+=("repo.maven.apache.org" "repo1.maven.org")
```

Each host is resolved to its addresses once, when the rules are applied. That
fails for a service such as Google's, which answers each lookup from a
different address, so the address a client later connects to is rarely one the
firewall saved. For such a service, append IPv4 CIDR ranges to
`FIREWALL_ADDRESS_RANGES` instead. A value that is not an IPv4 CIDR range is
skipped with a warning.

```bash
FIREWALL_ADDRESS_RANGES+=("142.250.0.0/15")
```

The file is sourced as root before any rule is flushed, so it can fill the list
from a published source when the rules are applied. Write the fetch as its own
assignment with `curl -f`, so that a failed fetch stops the firewall and leaves
the existing rules in place.

```bash
GOOGLE_IP_RANGES_JSON="$(curl -fsS --max-time 20 https://www.gstatic.com/ipranges/goog.json)"
FIREWALL_ADDRESS_RANGES+=($(jq -r '.prefixes[].ipv4Prefix // empty' <<<"$GOOGLE_IP_RANGES_JSON"))
```

To lift the firewall entirely, set `FIREWALL_ALLOW_ALL=true`.

Then rebuild the container. A plain restart, or running
`sudo /usr/local/bin/init-firewall.sh` again, is not enough. `init-firewall.sh`
runs as root, and the `node` user can run it through sudo, so it never reads the
copies of `conf.sh` in the workspace, which anything in the container can edit.
It reads only the copies baked into the image as root: the template's from the
base image, and the project's from the last step of `project-specific/Dockerfile`.
Each file must be owned by root and writable by no one else, or the firewall
refuses it. Keep both files to plain assignments, because they are sourced.

### Adding to devcontainer.json for one project

Some of what a project needs can only be said in `devcontainer.json`: a mount, a
VS Code extension, a `runArgs` entry, a host-side command. A Dockerfile cannot
add a mount, because mounts are attached when the container is created, not
when the image is built. Editing `.devcontainer/devcontainer.json` by hand does
not last, because `--reset` replaces it.

`.devcontainer/project-specific/devcontainer.overlay.json` is the project's overlay on
the template's `devcontainer.json`. `init.sh` seeds it as an empty object, `{}`,
and never overwrites it. It is not named `devcontainer.json`, because the dev
container tools take a `.devcontainer/<folder>/devcontainer.json` for a second
configuration and offer it as one. It holds only what the project adds or
changes:

```json
{
  "mounts": [
    "source=/run/user/1000/pulse,target=/run/user/1000/pulse,type=bind,readonly"
  ],
  "customizations": {
    "vscode": {
      "extensions": ["jetbrains.kotlin-server"]
    }
  }
}
```

Once the overlay holds anything, `init.sh` generates `devcontainer.json` on
every run, `--reset` included, as the template's copy with the overlay laid over
it. From then on a hand edit to the generated file is lost on the next run, so
change the overlay and re-run `init.sh`, then rebuild the container. While the
overlay is still `{}`, the older rule applies, and `devcontainer.json` is seeded
when missing and replaced only by `--reset`.

The two files are combined by type:

- An object over an object is merged key by key, by these same rules.
- An array over an array has the overlay's entries appended, and an entry the
  template already has is skipped. So `mounts`, `runArgs` and the extension list
  grow.
- A lifecycle command, such as `initializeCommand` or `postCreateCommand`, is
  replaced whole, even when both sides are arrays. An array there is one
  command's argument list, not a list of commands. Replacing
  `initializeCommand` or `postCreateCommand` drops the template's own, so a
  replacement has to run what the template's ran, and `init.sh` warns when the
  result no longer builds on the shared base image.
- Anything else takes the overlay's value, which is how a project changes one
  of the template's VS Code settings.

The overlay must be strict JSON, with no comments and no trailing commas, even
though `devcontainer.json` itself allows both. `init.sh` stops with an error,
and leaves the existing `devcontainer.json` as it was, when it cannot read the
overlay.

Prefer what needs no overlay. A directory the project wants to keep across
rebuilds can live in the workspace, which is already mounted, and an
environment variable can be an `ENV` in `project-specific/Dockerfile`.

### Changing the base image

Bump `BASE_IMAGE_VERSION` in `conf.sh` whenever you change
`dot_devcontainer/Dockerfile` or a file it copies, such as `init-firewall.sh` or
`conf.sh` itself.
The script builds the base image only when its tag is missing, so without a bump
every project keeps using the image it already has. Re-run `init.sh` to carry
the new version into a project, and rebuild its container.

### Rebuilding from scratch

VS Code's "Rebuild Without Cache" fails on a project built from this template.
It builds the project's layer with `--no-cache --pull`, and `--pull` makes
Docker ask Docker Hub for the project's alias, `devcontainer-base:project-...`,
which exists only in the local image store. The build stops with "pull access
denied". Use plain "Rebuild Container" instead, after one of these two steps on
the host.

To refresh the shared images only, for example to pick up newer packages or a
newer `node:20`, run this in the project:

```
.devcontainer/ensure-base-image.sh --rebuild
```

It rebuilds the base image with `--no-cache --pull`, and the stacks image, if
the project has one, with `--no-cache`. The container start re-points the
project's alias at the fresh image, and the project's layer is rebuilt on top of
it. Other projects on the same version pick up the refreshed image the next time
they rebuild.

To rebuild everything, the project's own layer included, as "Rebuild Without
Cache" would, close the project's VS Code window and run this from the
template's clone:

```
./clean-images.sh PROJECT_DIR
```

It lists what it will remove and asks first. It removes the project's
containers and images, the base image, the project's stacks image and the
aliases that point at them, prunes Docker's whole build cache, and pulls the
base image's `FROM` image again. The base image and the build cache are shared,
so other projects on the same version also build without cache next time, and
their aliases come back on their next start.

### Removing old base images

Old versions stay in Docker's image store until you remove them. List them with
`docker images devcontainer-base` and remove one with `docker image rm`. While a
project's alias still points at the same image, removing the version's tag
frees no space, because Docker only drops that one tag, so remove the aliases of
projects you no longer use as well.

### Limits

- The host runs `ensure-base-image.sh` with `bash` on every container start, so
  a host without bash, such as Windows outside WSL, cannot build the container.
- The project build finds the alias only in the local Docker image store. The
  default buildx builder reads that store, but a builder that uses the
  `docker-container` driver does not, and it fails trying to pull the alias.
- The firewall resolves each allowed host to its addresses once, when the rules
  are applied. A host behind a CDN, such as Maven Central or PyPI, can move to
  new addresses during a long session. Running
  `sudo /usr/local/bin/init-firewall.sh` resolves them again.
