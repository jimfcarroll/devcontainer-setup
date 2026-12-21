# Design note: tech stacks for init.sh

This note records the design for letting `init.sh` set a project up for the
languages and tools it uses, such as Kotlin, Java, Android or a web front end.
It was worked out with the user on 2026-12-17 and built the same day, as the
README's "Tech stacks" section describes.

## The problem

Today every project gets the same shared base image, and anything a language
needs beyond it is written by hand into the project's own
`.devcontainer/project-specific/` files. A Kotlin project, for example, has to
write the JDK install, the Gradle and Maven hosts for the firewall and the
Kotlin editor extension itself. Each project repeats that work, and the
knowledge stays in one project instead of the template.

The base `devcontainer.json` also assumes Python and JavaScript. It installs
Ruff, ESLint and Prettier for every project and makes Prettier the default
formatter for every file, so a Kotlin-only project formats its Kotlin files
with Prettier on save.

## Decisions

The user made each of these decisions on 2026-12-17.

1. **A tech stack is a template-owned piece that `init.sh` adds to a project.**
   Stacks belong to the template like the rest of `.devcontainer/`, and they
   are generated on every run from the project's list of stacks. They never go
   into the hand-written files of `project-specific/`, which stays the place
   for what is truly unique to one project.

2. **Stacks are built into an image of their own, between the base image and
   the project's image.** The base image stays shared by every project and
   never changes for one project's stacks. The chain is:

   ```
   devcontainer-base:<version>                  shared by every project
     → devcontainer-stacks:<version>-<stacks>   shared by projects with the same stacks
       → the project's image                    built from project-specific/Dockerfile
   ```

   Docker images stack in a line, so the unit that is shared is a combination
   of stacks rather than a single stack. Stacks are always applied in one fixed
   order, with each stack after the stacks it depends on and otherwise in
   alphabetical order, so the same set always gives the same image tag, and a
   different set still reuses the cached layers of the stacks they share at the
   front.

3. **Each stack can contribute three things.** It can add Dockerfile steps to
   the stacks image, entries to the firewall's settings, and a
   `devcontainer.json` overlay with editor extensions and settings. It can also
   append its own entries to the project's `.gitignore`, the way `init.sh`
   already appends `devcontainer-state/`.

4. **The firewall and `devcontainer.json` are composed in layers.** The
   firewall sources the template's `conf.sh`, then each stack's entries, then
   the project's `conf.sh`. `devcontainer.json` is always generated from the
   template, then each stack's overlay, then the project's
   `devcontainer.overlay.json`, using the merge that already combines extension
   lists.

5. **No stacks means a Python project.** The base image already has Python, `pip`,
   `uv` and the `venv` module, and `post-create.sh` builds `.venv` in every
   container and installs `requirements.txt` or `pyproject.toml` into it when
   either exists. So a project with no stacks is ready for Python, and
   `--python` is accepted as a flag that adds nothing, so that a command such as
   `--python --web` reads naturally.

6. **GUI, sound and Android are stacks of their own.** A Kotlin project does not
   always open a window, make sound or run on Android, so `--kotlin` brings in
   only the JVM and Kotlin support. A stack can depend on another, so asking
   for Kotlin or Android also brings in the JVM stack.

7. **The project's list of stacks is kept in `project-specific/`.** It is the
   one piece of state that must survive `--reset`, and that folder already
   belongs to the project and is never overwritten by an ordinary run.
   `init.sh` writes the list on a project's first run, and writes it empty
   when no stack flag is given, so that an empty list records the choice of no
   stacks.

8. **Stacks are chosen once, and changing them takes a deliberate reset.** A
   project with no list of stacks yet takes stack flags with no reset, so a new
   project starts with a plain `init.sh --kotlin --gui`. Once a list exists,
   even an empty one, changing it requires both `--reset` and the new
   `--reset-tech-stacks`, which empties the list before the new stack flags are
   recorded. A project first set up with no stacks therefore needs the same
   resets to add one later, which keeps a single rule for every change. `--reset-memory`
   stays separate and is not implied by either.

9. **Existing projects are not migrated.** A project that already installs a
   language by hand in its `project-specific/Dockerfile` keeps doing so, or is
   cleaned up by hand. Running `init.sh` with stack flags on such a project
   would add the stacks on top of the hand-written steps, so it should not be
   done until that file is cleaned up.

10. **Each stack's editor settings are a fixed overlay file of its own.** A
    stack's `devcontainer.overlay.json` is copied into the project as
    `.devcontainer/stacks/devcontainer.<stack>.overlay.json` and merged the same
    way as the project's overlay. `devcontainer.json` is built from the
    template, then each stack's overlay in stack order, then the project's
    `devcontainer.overlay.json`, so the project's own overlay always has the
    last word and is never edited.

11. **Google's IP ranges belong to the `kotlin` stack**, because Compose for
    desktop needs AndroidX artifacts from Google's Maven repository. The
    `android` stack loads them too, the list is fetched only once, and the
    firewall drops any domain or range it is given twice.

12. **Ruff, ESLint and Prettier stay in the base `devcontainer.json` for now.**
    Moving them into the `python` and `node` stacks changes every existing
    project, so it is a separate change.

13. **A stack can seed files into the project, and the `gradle` stack seeds
    Gradle's wrapper.** The user decided on 2026-12-17 that choosing a stack
    should install the wrapper when the project lacks one, and that a separate
    `gradle` stack owns it. A stack's `seed/` files are copied into the
    project's root only when missing, and then belong to the project. `android`
    requires `gradle`, and Decision 14 says when the languages bring it.

14. **Each language has a default build tool, which naming a build tool
    overrides.** The user decided on 2026-12-17 that `--kotlin` brings Gradle
    and `--java` brings Maven, and that `--java --gradle` or `--kotlin --maven`
    names the other one instead. When two languages' defaults disagree, as in
    `--java --kotlin`, Gradle wins. More than one build tool may be named, and a
    build tool that a stack requires, as `android` requires `gradle`, counts as
    named. The `maven` stack installs Apache Maven as the `mvn` command rather
    than seeding the Maven Wrapper, because the user uses `mvn`, and it takes a
    pinned Maven from Maven Central rather than Debian's older 3.8.7.

## The command line

| Situation | Command | Result |
|---|---|---|
| No list of stacks yet | `init.sh --kotlin --gui` | Records `kotlin` and `gui` and builds them, with no reset needed. |
| No list of stacks yet | `init.sh` | Records an empty list, which leaves a Python project. |
| Stacks recorded | `init.sh` | Rebuilds the recorded stacks as they are. |
| Stacks recorded | `init.sh --reset` | Resets the seeded files, and the recorded stacks survive. |
| A list recorded, even an empty one | `init.sh --java` | Fails, because changing the stacks needs `--reset --reset-tech-stacks`. |
| Any | `init.sh --reset-tech-stacks` | Fails, because `--reset-tech-stacks` needs `--reset`. |
| Stacks recorded | `init.sh --reset --reset-tech-stacks` | Resets everything and empties the list, which leaves a Python project. |
| Stacks recorded | `init.sh --reset --reset-tech-stacks --kotlin --python` | Resets everything and records exactly `kotlin` and `python`. |

## The first stacks

What the first stacks hold comes from a Kotlin Multiplatform game that was set
up by hand in December 2026, in which each of these pieces was needed and
tested.

- **`jvm`** installs Eclipse Temurin's JDK 21 from Adoptium's apt repository,
  because Debian 12 ships only OpenJDK 17, sets `JAVA_HOME`, and lets the
  firewall reach Maven Central.
- **`gradle`** depends on `jvm`, seeds Gradle's wrapper into a project that has
  no `gradlew`, sets `GRADLE_USER_HOME` to `/workspace/.gradle-home`, so that
  Gradle's downloads survive a rebuild of the container, lets the firewall
  reach Gradle's distribution servers and the Gradle Plugin Portal, and adds
  `.gradle/`, `.gradle-home/` and `build/` to `.gitignore`.
- **`maven`** depends on `jvm`, installs Apache Maven 3.9.16 from Maven Central,
  checked against its published SHA-512, as the `mvn` command, keeps its local
  repository in `/workspace/.m2/repository` through Maven's global settings,
  and adds `target/` and `.m2/` to `.gitignore`.
- **`java`** depends on `jvm`, adds the `vscjava.vscode-java-pack` extension,
  and has Maven as its default build tool.
- **`kotlin`** depends on `jvm`, has Gradle as its default build tool, adds the `jetbrains.kotlin-server` extension,
  loads Google's published IPv4 ranges into the firewall, and adds `.kotlin/`
  to `.gitignore`. The extension starts its language server
  only after a first-run setup screen that looks like a splash screen, so the
  README should say so.
- **`gui`** installs libGL, the Mesa drivers and the X11 libraries that AWT and
  Skia load, and sets `SKIKO_RENDER_API=SOFTWARE`, because Skia's OpenGL
  renderer hangs over VS Code's forwarded X connection. The host must admit
  the forwarded clients once per login with `xhost +SI:localuser:$(id -un)`.
- **`audio`** installs ALSA's PulseAudio plugin and points ALSA's default
  device at PulseAudio, sets `PULSE_SERVER`, and mounts the host's PulseAudio
  socket directory read-only through its overlay.
- **`android`** depends on `gradle`, installs the Android command-line tools,
  platform tools, platform and build tools, and loads Google's published IPv4
  ranges into `FIREWALL_ADDRESS_RANGES`, because Google's Maven hosts answer
  each lookup from different addresses.
- **`python`** adds nothing, because the base image already covers Python.
- **`node`** and **`web`** come later. `web` is meant as a front-end stack that
  brings in `node` and browser testing, using the Chromium libraries the base
  image already installs.


## Still open

- **The editor settings that the base imposes on every project.** Decision 12
  leaves Ruff, ESLint and Prettier in the base for now. Prettier is the default
  formatter for every file, Kotlin's included, until they move into the
  `python` and `node` stacks or Prettier is limited to the file types it
  formats.
- **Seeding an `.editorconfig`.** Decision 13 lets a stack seed files. Whether
  the `kotlin` stack should also seed a starting `.editorconfig`, the file at a
  project's root that tells editors and linters how to format each type of
  file, is not decided.
- **Sharing each stack on its own.** Large self-contained toolchains, such as
  the JDK or the Android SDK, could each be built into an image of their own,
  from which the stacks image copies files. That would let single stacks be
  shared across combinations, and it is an optimization for later.
