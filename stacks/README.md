# Tech stacks

Each directory here is a tech stack that `init.sh` can add to a project, and
its name is the flag that asks for it, so `stacks/kotlin/` is `--kotlin`. The
template's README explains how stacks are chosen and built. A stack directory
may hold any of these files, and every file is optional.

- `Dockerfile` holds steps for the shared stacks image, with no `FROM`. The
  steps start as `USER node` and must end as `USER node`, because each stack's
  steps follow the previous stack's.
- `conf.sh` holds the stack's additions to the egress firewall's settings, as
  plain assignments, in the same form as a project's `conf.sh`.
- `devcontainer.overlay.json` holds the stack's additions to
  `devcontainer.json`, such as extensions, settings and mounts. It is merged
  after the template's copy and before the project's own overlay.
- `gitignore` holds lines that `init.sh` appends to the project's `.gitignore`
  when they are missing.
- `requires` names the stacks this one needs, one per line.
- `build-tool` marks the stack as a build tool and holds its rank, a number.
  When two languages' default build tools disagree, the one with the lowest
  rank wins.
- `default-build-tool` names a language's default build tool. It is added only
  when no build tool is asked for or required, so `--java --gradle` gives
  Gradle and no Maven.
- `seed/` holds files that `init.sh` copies into the project's root, at the
  same relative paths, when the project does not have them. From then on they
  are the project's own, and no later run, not even `--reset`, overwrites them.
- `README.md` describes the stack and is not copied into a project.
- Any other file is copied into the project's `.devcontainer/stacks/<name>/`,
  where the stack's `Dockerfile` can `COPY` it as `<name>/<file>`.

A stack's name may hold only lowercase letters and digits, because it becomes
part of a Docker image tag. Bump `BASE_IMAGE_VERSION` in the template's
`conf.sh` whenever a stack changes, or projects keep using the stacks image
they already have.
