#!/usr/bin/env bash
set -euo pipefail

# init.sh — Initialize or reset a project's devcontainer setup.
#
# Usage: init.sh [--reset] [--reset-memory] [--reset-tech-stacks] [--STACK ...] TARGET_PROJECT_DIR
#   --reset              overwrite baseline files even if they exist
#   --reset-memory       also wipe auto memory (destructive)
#   --reset-tech-stacks  replace the project's tech stacks; needs --reset
#   --STACK              add the tech stack in stacks/STACK, such as --kotlin
#   --help               list the tech stacks, each with the stacks it implies,
#                        whether it is a build tool, and its default build tool
#
# It needs bash and either jq or python3, which write its JSON files. jq is used
# when both are installed. --help needs neither.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STACKS_SRC="$SCRIPT_DIR/stacks"
RESET=0
RESET_MEMORY=0
RESET_TECH_STACKS=0
REQUESTED_STACKS=()
TARGET=""

usage() {
  echo "Usage: init.sh [--reset] [--reset-memory] [--reset-tech-stacks] [--STACK ...] TARGET_DIR"
  echo "Tech stacks:"
  describe_stacks
}

# file_lines PATH
# Prints the lines of PATH with the blanks and the # comments left out, and the
# spaces around each line trimmed. A missing file prints nothing.
file_lines() {
  local line
  [[ -f "$1" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    echo "$line"
  done < "$1"
}

# stack_file_lines STACK FILE
# Prints the lines of stacks/STACK/FILE, as file_lines does.
stack_file_lines() {
  file_lines "$STACKS_SRC/$1/$2"
}

# implied_stacks STACK
# Prints every stack that STACK's requires files reach, not only the direct
# ones, once each and sorted.
implied_stacks() {
  local found=" " pending next name
  pending="$(stack_file_lines "$1" requires)"
  while [[ -n "$pending" ]]; do
    next=""
    for name in $pending; do
      [[ "$found" == *" $name "* ]] && continue
      found="$found$name "
      next="$next $(stack_file_lines "$name" requires)"
    done
    pending="${next//[[:space:]]/ }"
    pending="${pending#"${pending%%[! ]*}"}"
  done
  for name in $found; do echo "$name"; done | LC_ALL=C sort
}

# describe_stacks
# Prints one line per tech stack in stacks/, naming the stacks it implies,
# whether it is a build tool, and its default build tool. It reads the same
# requires, build-tool and default-build-tool files that resolve_stacks reads
# further down. It is plain bash, because --help runs on the host, where only
# bash can be counted on.
describe_stacks() {
  local dir name width=0 notes implied defaults
  for dir in "$STACKS_SRC"/*/; do
    name="$(basename "$dir")"
    (( ${#name} + 2 > width )) && width=$(( ${#name} + 2 ))
  done
  for dir in "$STACKS_SRC"/*/; do
    name="$(basename "$dir")"
    notes=""
    implied="$(implied_stacks "$name" | sed 's/^/--/' | paste -sd, - | sed 's/,/, /g')"
    [[ -n "$implied" ]] && notes="implies $implied"
    if [[ -n "$(stack_file_lines "$name" build-tool)" ]]; then
      notes="${notes:+$notes; }build tool"
    fi
    defaults="$(stack_file_lines "$name" default-build-tool | sed 's/^/--/' | paste -sd, - | sed 's/,/, /g')"
    [[ -n "$defaults" ]] && notes="${notes:+$notes; }defaults to $defaults"
    if [[ -n "$notes" ]]; then
      printf '  %-*s  (%s)\n' "$width" "--$name" "$notes"
    else
      printf '  %s\n' "--$name"
    fi
  done
}

# Every directory in stacks/ is a flag of its own name, so adding a stack needs
# no change here. Any other option is an error rather than a target directory.
while [[ $# -gt 0 ]]; do
  case "$1" in
    --reset)             RESET=1; shift ;;
    --reset-memory)      RESET_MEMORY=1; shift ;;
    --reset-tech-stacks) RESET_TECH_STACKS=1; shift ;;
    -h|--help)           usage; exit 0 ;;
    --*)
      stack="${1#--}"
      if [[ "$stack" =~ ^[a-z0-9]+$ ]] && [[ -d "$STACKS_SRC/$stack" ]]; then
        REQUESTED_STACKS+=("$stack")
      else
        echo "ERROR: unknown option $1. Run init.sh --help for the options and tech stacks." >&2
        exit 1
      fi
      shift ;;
    -*)
      echo "ERROR: unknown option $1. Run init.sh --help for the options and tech stacks." >&2
      exit 1 ;;
    *)
      [[ -z "$TARGET" ]] || { echo "ERROR: more than one target directory given: $TARGET and $1" >&2; exit 1; }
      TARGET="$1"; shift ;;
  esac
done

[[ -z "$TARGET" ]] && { echo "ERROR: target project directory required"; exit 1; }
[[ -d "$TARGET" ]] || { echo "ERROR: $TARGET is not a directory"; exit 1; }
TARGET="$(cd "$TARGET" && pwd)"

# The JSON steps, merge_json and overlay_devcontainer_json, come from one of two
# files that define them alike: funcs_jq.sh when jq is installed, and otherwise
# funcs_python.sh when python3 is. With neither, the run stops here, before it
# has written anything.
if command -v jq >/dev/null 2>&1; then
  echo "Using jq for JSON."
  source "$SCRIPT_DIR/funcs_jq.sh"
elif command -v python3 >/dev/null 2>&1; then
  echo "Using python3 for JSON."
  source "$SCRIPT_DIR/funcs_python.sh"
else
  echo "ERROR: init.sh needs jq or python3 to write its JSON files, and neither is" >&2
  echo "       installed. Install one of them; jq is used when both are present." >&2
  exit 1
fi

DEVCONTAINER="$TARGET/.devcontainer"
STACK_LIST="$DEVCONTAINER/project-specific/tech-stacks"

# A project's tech stacks are chosen once. A project with no list yet takes
# stack flags with no reset. Once the list exists, even empty, it changes only
# with --reset --reset-tech-stacks, and --reset-tech-stacks never stands alone.
# These checks run before anything is written, so a refused run changes nothing.
if [[ $RESET_TECH_STACKS -eq 1 && $RESET -eq 0 ]]; then
  echo "ERROR: --reset-tech-stacks needs --reset as well." >&2
  exit 1
fi
if [[ ${#REQUESTED_STACKS[@]} -gt 0 && -f "$STACK_LIST" && $RESET_TECH_STACKS -eq 0 ]]; then
  echo "ERROR: this project's tech stacks are already chosen in $STACK_LIST." >&2
  echo "       To replace them, run init.sh --reset --reset-tech-stacks with the new stack flags." >&2
  exit 1
fi
STATE="$TARGET/devcontainer-state"
HOME_CLAUDE="$STATE/claude/.claude"
PROJ_CLAUDE="$TARGET/.claude"

should_seed() { [[ $RESET -eq 1 ]] || [[ ! -f "$1" ]]; }

# run_jcm_install
# Hands jCodeMunch ownership of its MCP registration, its default hooks and the
# agent skill. The template deliberately does NOT pin copies of these -- a
# hand-minimised subset would silently miss upstream refinements, and `install`
# skips anything it finds "already present", so a stale copy would never be
# corrected.
#
# `--policy` and `--guidance` are left out on purpose, here and in
# post-create.sh. `--policy` appends a long policy block to ~/.claude/CLAUDE.md
# that every session loads, and `--guidance` adds steering hooks on
# Read/Grep/Glob/Bash, SessionStart and SubagentStart. Neither one affects
# approval prompts (that is the tool surface, below), and the template's
# CLAUDE.md carries its own two-sentence rule for using the index instead.
#
# Verified safe: idempotent (repeat runs leave CLAUDE.md byte-identical), and it
# preserves unrelated hooks such as memory-gate.py.
#
# What the template DOES pin is the tool surface: `tool_surface=full`, set below
# and in post-create.sh on every creation. Claude Code runs an MCP tool silently
# in plan mode only when the server marks it read-only; under the `counter`
# front door the only query path is order/route, which upstream marks
# non-read-only, so plan mode prompted on every call. On `full` the six core
# read tools load up front, all read-only, and plan mode is silent. A
# `permissions.allow` rule or a PreToolUse `allow` hook cannot reach that gate
# (Claude Code docs: a PreToolUse allow "has no effect" in plan mode), which is
# why the hook this template once pinned is gone (2026-10-28).
#
# Registration is normalised after `install`: one entry, local scope, the
# pinned binary. post-create.sh carries the reasoning; the two must agree.
#
# No-op when the binary is absent -- the normal case when init.sh runs on a host.
run_jcm_install() {
  command -v jcodemunch-mcp >/dev/null 2>&1 || {
    echo "  (jcodemunch-mcp not on PATH -- configured at container build instead)"
    return 0
  }
  echo "  Running jcodemunch-mcp install..."

  # install_agents_md() writes to Path.cwd(), so run from the target project or
  # AGENTS.md lands wherever init.sh happened to be invoked from.
  #
  # CLAUDE_CONFIG_DIR steers `claude mcp add` but NOT jcodemunch-mcp itself,
  # which resolves the global config from HOME (verified 2026-09-20: pointing
  # only CLAUDE_CONFIG_DIR at a scratch dir left it reporting, and reading,
  # /home/node/.claude). That is right in the normal case -- inside a project's
  # own container ~/.claude IS its devcontainer-state mount -- but running
  # init.sh from inside one container against a DIFFERENT project configures
  # this container's ~/.claude, not the target's.
  local had_agents=0
  [[ -f "$TARGET/AGENTS.md" ]] && had_agents=1

  # Surface before install, so install sees `full`.
  jcodemunch-mcp config set tool_surface full       || echo "  WARNING: config set tool_surface failed" >&2
  jcodemunch-mcp config set surface_offer_seen true || echo "  WARNING: config set surface_offer_seen failed" >&2

  ( cd "$TARGET" && CLAUDE_CONFIG_DIR="$HOME_CLAUDE" \
      jcodemunch-mcp install claude-code --skills --skills-scope global ) \
    || echo "  WARNING: jcodemunch-mcp install returned non-zero" >&2

  # Upstream bug: `install <agent>` writes AGENTS.md unconditionally, while the
  # sibling Cursor/Windsurf policies gate on `<name> in selected_names`. AGENTS.md
  # should gate on {"Codex","opencode"} & selected_names -- both ARE detected
  # clients (cli/init.py:313-318), so the gate is available and simply unused.
  # Claude Code never reads AGENTS.md, so for a claude-code-only install it is
  # pure litter.
  #
  # Conditional on purpose, twice over:
  #   - only when install CREATED it (had_agents==0), so an authored AGENTS.md
  #     that install merely appended to is never destroyed;
  #   - only when it exists, so this quietly becomes a no-op if upstream fixes
  #     the gate. Nothing to un-wire later.
  if [[ $had_agents -eq 0 && -f "$TARGET/AGENTS.md" ]]; then
    rm -f "$TARGET/AGENTS.md"
    echo "  removed AGENTS.md (install writes it unconditionally; Claude Code does not read it)"
  fi

  # Local scope is keyed by the launch directory, /workspace in every container
  # of this family, so the normalisation only makes sense from inside one.
  if [[ "$TARGET" == /workspace ]] && command -v claude >/dev/null 2>&1; then
    ( cd "$TARGET" && export CLAUDE_CONFIG_DIR="$HOME_CLAUDE" && \
      { claude mcp remove jcodemunch -s user  >/dev/null 2>&1 || true; } && \
      { claude mcp remove jcodemunch -s local >/dev/null 2>&1 || true; } && \
      claude mcp add -s local jcodemunch "$HOME/.local/bin/jcodemunch-mcp" ) \
      || echo "  WARNING: MCP registration failed" >&2
  fi
}

# --- .devcontainer/ ---
echo "Setting up .devcontainer/..."
mkdir -p "$DEVCONTAINER"
cp "$SCRIPT_DIR/dot_devcontainer/Dockerfile" "$DEVCONTAINER/"
cp "$SCRIPT_DIR/dot_devcontainer/init-firewall.sh" "$DEVCONTAINER/"
cp "$SCRIPT_DIR/dot_devcontainer/post-create.sh" "$DEVCONTAINER/"

# The shared base image, baseline-owned like the scripts above. The Dockerfile
# copied above is the base image; ensure-base-image.sh runs on the host as
# devcontainer.json's initializeCommand, builds that image when it is missing,
# and points the project's alias at it. conf.sh carries the template's
# settings, the base image's version among them, and both the script and the
# Dockerfile read it from .devcontainer/ so the project never depends on a clone
# of this template being present. conf.sh replaced template.conf, so a stale
# copy of that is removed.
cp "$SCRIPT_DIR/conf.sh" "$DEVCONTAINER/"
rm -f "$DEVCONTAINER/template.conf"
cp "$SCRIPT_DIR/dot_devcontainer/ensure-base-image.sh" "$DEVCONTAINER/"
chmod +x "$DEVCONTAINER/ensure-base-image.sh"

# project-specific/ is the project's own layer on top of the base image, and its
# conf.sh holds the project's additions to the template's settings. Each file is
# seeded when missing and NEVER overwritten, not even by --reset, for the same
# reason as docs/invariants.md: from the moment it exists it holds the project's
# own packages, files and settings, and a reset that restored the template's
# bare copy would silently drop them. conf.sh is always seeded, even beside an
# existing Dockerfile, because the seeded Dockerfile copies it and a COPY of a
# missing file fails the build. devcontainer.overlay.json is the project's
# overlay on the template's devcontainer.json; it is seeded as an empty object,
# and the step that writes .devcontainer/devcontainer.json below reads it.
#
# The overlay is not named devcontainer.json on purpose. The dev container tools
# take a .devcontainer/<folder>/devcontainer.json for a second configuration and
# offer it beside the real one. It was seeded under that name at first, so a
# project stamped then has its file renamed here, contents and all. If both
# names exist, the old one is left alone and reported, because only the project
# can say which of the two it meant.
mkdir -p "$DEVCONTAINER/project-specific"
if [[ -e "$DEVCONTAINER/project-specific/devcontainer.json" ]]; then
  if [[ ! -e "$DEVCONTAINER/project-specific/devcontainer.overlay.json" ]]; then
    mv "$DEVCONTAINER/project-specific/devcontainer.json" \
       "$DEVCONTAINER/project-specific/devcontainer.overlay.json"
    echo "  Renamed project-specific/devcontainer.json to devcontainer.overlay.json."
  else
    echo "  WARNING: $DEVCONTAINER/project-specific/ holds both devcontainer.json" >&2
    echo "           and devcontainer.overlay.json. Only devcontainer.overlay.json is" >&2
    echo "           read. Move anything you need out of devcontainer.json and delete" >&2
    echo "           it, or VS Code offers it as a second container configuration." >&2
  fi
fi
for seed in Dockerfile conf.sh devcontainer.overlay.json; do
  if [[ ! -e "$DEVCONTAINER/project-specific/$seed" ]]; then
    echo "  Seeding .devcontainer/project-specific/$seed..."
    cp "$SCRIPT_DIR/dot_devcontainer/project-specific/$seed" "$DEVCONTAINER/project-specific/"
  fi
done

# --- Tech stacks ---
# The list of the project's tech stacks is project-specific/tech-stacks, one
# requested stack per line. It is the one file in project-specific/ that init.sh
# writes: on the project's first run, empty when no stack flag is given, and
# again under --reset --reset-tech-stacks. The checks near the top have already
# refused any other attempt to change it.
if [[ ! -f "$STACK_LIST" || $RESET_TECH_STACKS -eq 1 ]]; then
  echo "  Recording the tech stacks in project-specific/tech-stacks..."
  printf '%s\n' ${REQUESTED_STACKS[@]+"${REQUESTED_STACKS[@]}"} | sed '/^$/d' | sort -u > "$STACK_LIST"
fi

# The requested stacks and every stack they require, in a fixed order: each
# stack after the stacks it requires, and otherwise in alphabetical order. The
# same set therefore always gives the same stacks image and reuses its cache.
#
# A build tool is a stack with a build-tool file, which holds its rank. A
# language stack may name its default build tool in a default-build-tool file,
# as java names maven and kotlin names gradle. When the requested stacks and
# what they require include no build tool, the defaults of those stacks are
# added, and if they disagree, the build tool with the lowest rank wins, which
# is gradle. A build tool that is asked for, or that a stack requires, as
# android requires gradle, overrides every default, and more than one may be
# asked for.
# stack_closure ORIGIN NAME...
# Prints each NAME and every stack its requires files reach, once each and
# sorted. ORIGIN is where the names came from, for the error a name the
# template does not have stops it with.
stack_closure() {
  local origin="$1" found=" " name last line
  shift
  local pending=("$@")
  while [[ ${#pending[@]} -gt 0 ]]; do
    last=$(( ${#pending[@]} - 1 ))
    name="${pending[$last]}"
    unset "pending[$last]"
    [[ "$found" == *" $name "* ]] && continue
    if [[ ! -d "$STACKS_SRC/$name" ]]; then
      echo "ERROR: $origin names the tech stack $name, which the template does not have." >&2
      return 1
    fi
    found="$found$name "
    while IFS= read -r line; do
      pending+=("$line")
    done < <(stack_file_lines "$name" requires)
  done
  for name in $found; do echo "$name"; done | LC_ALL=C sort
}

resolve_stacks() {
  local wanted=() needed=() order=() line name tool rank closure
  local chosen="" chosen_rank="" has_tool=0 done=" " ready remaining ok req
  while IFS= read -r line; do
    wanted+=("$line")
  done < <(file_lines "$STACK_LIST")
  closure="$(stack_closure "$STACK_LIST" ${wanted[@]+"${wanted[@]}"})" || return 1
  needed=($closure)

  for name in ${needed[@]+"${needed[@]}"}; do
    [[ -n "$(stack_file_lines "$name" build-tool)" ]] && has_tool=1
  done
  if [[ $has_tool -eq 0 ]]; then
    for name in ${needed[@]+"${needed[@]}"}; do
      while IFS= read -r tool; do
        rank=""
        [[ -d "$STACKS_SRC/$tool" ]] && rank="$(stack_file_lines "$tool" build-tool | head -n 1)"
        if [[ -z "$rank" ]]; then
          echo "ERROR: the tech stack $name names $tool as its default build tool, which is not a build tool stack." >&2
          return 1
        fi
        if [[ -z "$chosen" ]] || (( rank < chosen_rank )) \
           || { (( rank == chosen_rank )) && [[ "$tool" < "$chosen" ]]; }; then
          chosen="$tool"
          chosen_rank="$rank"
        fi
      done < <(stack_file_lines "$name" default-build-tool)
    done
    if [[ -n "$chosen" ]]; then
      closure="$(stack_closure "$STACK_LIST" ${wanted[@]+"${wanted[@]}"} "$chosen")" || return 1
      needed=($closure)
    fi
  fi

  # Each pass takes the first stack, alphabetically, whose required stacks are
  # all placed already.
  while [[ ${#order[@]} -lt ${#needed[@]} ]]; do
    ready=""
    for name in "${needed[@]}"; do
      [[ "$done" == *" $name "* ]] && continue
      ok=1
      while IFS= read -r req; do
        [[ "$done" == *" $req "* ]] || { ok=0; break; }
      done < <(stack_file_lines "$name" requires)
      if [[ $ok -eq 1 ]]; then
        ready="$name"
        break
      fi
    done
    if [[ -z "$ready" ]]; then
      remaining=""
      for name in "${needed[@]}"; do
        [[ "$done" == *" $name "* ]] || remaining="${remaining:+$remaining, }$name"
      done
      echo "ERROR: the template's tech stacks require each other in a loop: $remaining" >&2
      return 1
    fi
    order+=("$ready")
    done="$done$ready "
  done
  [[ ${#order[@]} -eq 0 ]] || printf '%s\n' "${order[@]}"
}
RESOLVED_STACKS=()
resolved="$(resolve_stacks)" || exit 1
while IFS= read -r stack; do
  [[ -n "$stack" ]] && RESOLVED_STACKS+=("$stack")
done <<< "$resolved"

# .devcontainer/stacks/ is generated on every run and belongs to the template, so
# it is removed and written again whole. It holds the stacks image's Dockerfile,
# the stacks' firewall settings as stacks.conf, each stack's support files under
# its own name, each stack's devcontainer.<stack>.overlay.json, and STACKS, the
# resolved stacks in order, which ensure-base-image.sh names the image after.
# With no stacks the directory does not exist, and the project builds on the
# base image directly.
STACKS_OUT="$DEVCONTAINER/stacks"
rm -rf "$STACKS_OUT"
STACK_OVERLAYS=()
if [[ ${#RESOLVED_STACKS[@]} -gt 0 ]]; then
  echo "  Writing .devcontainer/stacks/ for: ${RESOLVED_STACKS[*]}"
  mkdir -p "$STACKS_OUT"
  printf '%s\n' "${RESOLVED_STACKS[@]}" > "$STACKS_OUT/STACKS"
  {
    echo "# Generated by init.sh from the template's tech stacks. Do not edit it: it is"
    echo "# written again on every run. ensure-base-image.sh builds it on the host as the"
    echo "# shared stacks image, between the base image and project-specific/Dockerfile."
    echo "ARG BASE_IMAGE"
    echo 'FROM ${BASE_IMAGE}'
  } > "$STACKS_OUT/Dockerfile"
  {
    echo "# Generated by init.sh from the template's tech stacks. Do not edit it: it is"
    echo "# written again on every run. The stacks image bakes it in as root, and the"
    echo "# egress firewall sources it after the template's conf.sh and before the"
    echo "# project's."
  } > "$STACKS_OUT/stacks.conf"
  for stack in "${RESOLVED_STACKS[@]}"; do
    src="$STACKS_SRC/$stack"
    if [[ -f "$src/Dockerfile" ]]; then
      { echo ""; echo "# --- tech stack: $stack ---"; cat "$src/Dockerfile"; } >> "$STACKS_OUT/Dockerfile"
    fi
    if [[ -f "$src/conf.sh" ]]; then
      { echo ""; echo "# --- tech stack: $stack ---"; cat "$src/conf.sh"; } >> "$STACKS_OUT/stacks.conf"
    fi
    if [[ -f "$src/devcontainer.overlay.json" ]]; then
      cp "$src/devcontainer.overlay.json" "$STACKS_OUT/devcontainer.$stack.overlay.json"
      STACK_OVERLAYS+=("$STACKS_OUT/devcontainer.$stack.overlay.json")
    fi
    for file in "$src"/*; do
      [[ -e "$file" ]] || continue
      case "$(basename "$file")" in
        Dockerfile|conf.sh|devcontainer.overlay.json|gitignore|requires|README.md|seed|build-tool|default-build-tool) continue ;;
      esac
      mkdir -p "$STACKS_OUT/$stack"
      cp -R "$file" "$STACKS_OUT/$stack/"
    done
  done
  {
    echo ""
    echo "# Keep this step last. It bakes the stacks' firewall settings into the image"
    echo "# as root, which is the only copy the egress firewall reads."
    echo "COPY --chown=root:root --chmod=0644 stacks.conf /etc/devcontainer/stacks.conf"
  } >> "$STACKS_OUT/Dockerfile"
fi

# Each stack's seed/ holds files the project needs at its root, such as Gradle's
# wrapper. Each one is copied, at the same relative path and with its mode, only
# when the project does not have it, and from then on it is the project's own:
# no later run, not even --reset, overwrites it, because the project changes it
# itself, as when it upgrades its wrapper.
for stack in ${RESOLVED_STACKS[@]+"${RESOLVED_STACKS[@]}"}; do
  seed_dir="$STACKS_SRC/$stack/seed"
  [[ -d "$seed_dir" ]] || continue
  while IFS= read -r rel; do
    rel="${rel#./}"
    if [[ ! -e "$TARGET/$rel" ]]; then
      echo "  Seeding $rel from the $stack tech stack..."
      mkdir -p "$(dirname "$TARGET/$rel")"
      cp -p "$seed_dir/$rel" "$TARGET/$rel"
    fi
  done < <(cd "$seed_dir" && find . -type f | sort)
done

# The jCodeMunch file watcher, baseline-owned like the scripts above.
#
# Two pieces, and they are separate on purpose:
#   - jcodemunch-watch/ is a local devcontainer Feature. install.sh puts
#     jcodemunch-mcp (with watchfiles) into the IMAGE, and launch.sh is spliced
#     into PID 1's startup so the watcher starts before postCreateCommand runs.
#   - start-jcodemunch-watch.sh holds the actual logic and is read from the
#     workspace at every container start, so editing it needs a restart, not a
#     rebuild.
# Both files explain the reasoning at length; read them before changing either.
#
# The directory is replaced rather than merged, so a file dropped from the
# template does not linger in the project.
cp "$SCRIPT_DIR/dot_devcontainer/start-jcodemunch-watch.sh" "$DEVCONTAINER/"
chmod +x "$DEVCONTAINER/start-jcodemunch-watch.sh"
rm -rf "$DEVCONTAINER/jcodemunch-watch"
cp -r "$SCRIPT_DIR/dot_devcontainer/jcodemunch-watch" "$DEVCONTAINER/"
chmod +x "$DEVCONTAINER/jcodemunch-watch/install.sh" "$DEVCONTAINER/jcodemunch-watch/launch.sh"

# The deferred egress firewall: a second local Feature, same mechanism as the
# watcher's launch.sh and for the same reason -- a background process started
# from postStartCommand does not survive the hook (measured 2026-10-25; the
# container ran wide open). init-firewall.sh (copied above) and its sudoers rule
# belong to the Dockerfile; this Feature only owns the PID 1 entrypoint that
# launches it in --after-extensions mode. Replaced, not merged, like the watcher.
rm -rf "$DEVCONTAINER/firewall-deferred"
cp -r "$SCRIPT_DIR/dot_devcontainer/firewall-deferred" "$DEVCONTAINER/"
chmod +x "$DEVCONTAINER/firewall-deferred/install.sh" "$DEVCONTAINER/firewall-deferred/launch.sh"

# devcontainer.json, written one of two ways.
#
# A project whose overlay, project-specific/devcontainer.overlay.json, holds anything
# has its devcontainer.json generated on EVERY run: the template's copy with the
# overlay laid over it. The overlay is where that project's mounts, extensions
# and settings live, so the generated file is never edited by hand, and a newer
# template reaches it on a plain run the same way it reaches the scripts above.
# This is what lets a project's additions survive --reset, which the overlay
# itself is never touched by.
#
# A project whose overlay is still the empty object keeps the older rule: the
# template's copy is seeded when the file is missing and replaced only by
# --reset. That leaves a devcontainer.json that was edited by hand before the
# overlay existed alone until its project moves the edits into the overlay.
#
# An overlay that cannot be read stops the run here, before the checks below
# report on a file that was not rewritten. DCJ_RESTORE is how those checks tell
# the reader to get a piece of the template's copy back, which differs between
# the two ways.
overlay_rc=0
overlay_devcontainer_json \
  "$SCRIPT_DIR/dot_devcontainer/devcontainer.json" \
  "$DEVCONTAINER/devcontainer.json" \
  ${STACK_OVERLAYS[@]+"${STACK_OVERLAYS[@]}"} \
  "$DEVCONTAINER/project-specific/devcontainer.overlay.json" || overlay_rc=$?
case "$overlay_rc" in
  0)
    echo "  Wrote devcontainer.json from the template, the tech stacks' overlays and project-specific/devcontainer.overlay.json."
    DCJ_RESTORE="take the key that replaces it out of project-specific/devcontainer.overlay.json"
    ;;
  3)
    if should_seed "$DEVCONTAINER/devcontainer.json"; then
      cp "$SCRIPT_DIR/dot_devcontainer/devcontainer.json" "$DEVCONTAINER/"
    fi
    DCJ_RESTORE="re-run with --reset to take the template's copy"
    ;;
  *)
    echo "ERROR: devcontainer.json was not written. Fix the overlay and run init.sh again." >&2
    exit 1
    ;;
esac

if [[ "$RESET" -eq 1 ]] && [[ -e "$DEVCONTAINER"/devcontainer-lock.json ]]; then
    rm "$DEVCONTAINER"/devcontainer-lock.json
fi

# Without an overlay, devcontainer.json is seeded only when missing (or on
# --reset), and with one the overlay can replace any part of the template's
# copy, a lifecycle command included. Either way an existing
# project keeps its own -- and would then carry the watcher's files without ever
# registering the Feature that installs and starts them. That is worse than not
# copying them: post-create.sh no longer installs jcodemunch-mcp itself, because
# the Feature is supposed to have done it at image build. Say so loudly rather
# than leave a container with no jcodemunch-mcp and a watcher that never runs.
if ! grep -q "jcodemunch-watch" "$DEVCONTAINER/devcontainer.json"; then
  echo "  WARNING: $DEVCONTAINER/devcontainer.json does not register the" >&2
  echo "           jcodemunch-watch Feature. Add this to its \"features\" block:" >&2
  echo "               \"./jcodemunch-watch\": {}" >&2
  echo "           or $DCJ_RESTORE." >&2
  echo "           Until then jcodemunch-mcp is not installed and the index" >&2
  echo "           updates on Edit/Write only, so it WILL drift." >&2
fi
if ! grep -q "firewall-deferred" "$DEVCONTAINER/devcontainer.json"; then
  echo "  WARNING: $DEVCONTAINER/devcontainer.json does not register the" >&2
  echo "           firewall-deferred Feature. Add this to its \"features\" block:" >&2
  echo "               \"./firewall-deferred\": {}" >&2
  echo "           and drop any postStartCommand that runs init-firewall.sh" >&2
  echo "           (set \"waitFor\" to \"postCreateCommand\"). Until then the" >&2
  echo "           egress firewall never comes up: the Feature is what starts it." >&2
fi
# A devcontainer.json from before the base image split still builds the
# template's Dockerfile directly, so the project's layer never reaches the image.
if ! grep -q "ensure-base-image.sh" "$DEVCONTAINER/devcontainer.json" \
   || ! grep -q "project-specific/Dockerfile" "$DEVCONTAINER/devcontainer.json"; then
  echo "  WARNING: $DEVCONTAINER/devcontainer.json does not build on the shared" >&2
  echo "           base image. Give it the template's \"initializeCommand\", which" >&2
  echo "           runs ensure-base-image.sh, and its \"build\" block, which builds" >&2
  echo "           project-specific/Dockerfile, or $DCJ_RESTORE." >&2
  echo "           Until then project-specific/ never reaches the image." >&2
fi
# A project-specific/Dockerfile seeded before conf.sh existed never copies it into
# the image, and the firewall reads only that baked copy, so the project's
# settings would be silently ignored.
if ! grep -q "/etc/devcontainer/project-specific/conf.sh" "$DEVCONTAINER/project-specific/Dockerfile"; then
  echo "  WARNING: $DEVCONTAINER/project-specific/Dockerfile does not copy" >&2
  echo "           conf.sh into the image. Add this as its last step:" >&2
  echo "               COPY --chown=root:root --chmod=0644 conf.sh /etc/devcontainer/project-specific/conf.sh" >&2
  echo "           Until then the firewall ignores project-specific/conf.sh." >&2
fi

# --- devcontainer-state/ (mount targets) ---
echo "Setting up devcontainer-state/..."
mkdir -p "$HOME_CLAUDE"
mkdir -p "$STATE/commandhistory/commandhistory"

# --- ~/.claude/ baseline files ---
echo "Seeding ~/.claude/ baseline..."
# CLAUDE.md always overwrites (baseline-owned).
cp "$SCRIPT_DIR/home_dot_claude/CLAUDE.md" "$HOME_CLAUDE/"
# statusline always overwrites (baseline-owned).
# settings.json: always merge, so session choices Claude Code writes itself
# (model, effort) survive every run while the template still owns its keys.
if [[ -f "$HOME_CLAUDE/settings.json" ]]; then
  merge_json "$SCRIPT_DIR/home_dot_claude/settings.json" "$HOME_CLAUDE/settings.json"
else
  cp "$SCRIPT_DIR/home_dot_claude/settings.json" "$HOME_CLAUDE/"
fi
cp "$SCRIPT_DIR/home_dot_claude/statusline-context.py" "$HOME_CLAUDE/"
chmod +x "$HOME_CLAUDE/statusline-context.py"
# rules/ always overwrite (baseline-owned)
mkdir -p "$HOME_CLAUDE/rules"
cp "$SCRIPT_DIR/home_dot_claude/rules/"*.md "$HOME_CLAUDE/rules/"
# hooks/ always overwrite (baseline-owned)
mkdir -p "$HOME_CLAUDE/hooks"
cp "$SCRIPT_DIR/home_dot_claude/hooks/"*.py "$HOME_CLAUDE/hooks/"
chmod +x "$HOME_CLAUDE/hooks/"*.py

# --- <workspace>/.claude/ ---
echo "Seeding project .claude/..."
mkdir -p "$PROJ_CLAUDE/skills"
if [[ ! -f "$PROJ_CLAUDE/settings.json" ]]; then
  cp "$SCRIPT_DIR/project_dot_claude/settings.json" "$PROJ_CLAUDE/"
elif [[ $RESET -eq 1 ]]; then
  merge_json "$SCRIPT_DIR/project_dot_claude/settings.json" "$PROJ_CLAUDE/settings.json"
fi
# Every skill in project_dot_claude/skills/ is seeded when the project lacks it,
# and the project may then tailor its copy. --reset replaces each of the
# template's skills whole, so a file the template has since dropped does not
# linger. A skill the project added itself is not the template's, and neither a
# plain run nor --reset touches it.
for skill_dir in "$SCRIPT_DIR/project_dot_claude/skills"/*; do
  [[ -d "$skill_dir" ]] || continue
  skill="$(basename "$skill_dir")"
  if should_seed "$PROJ_CLAUDE/skills/$skill/SKILL.md"; then
    rm -rf "$PROJ_CLAUDE/skills/$skill"
    cp -R "$skill_dir" "$PROJ_CLAUDE/skills/$skill"
  fi
done

# --- <workspace>/docs/invariants.md ---
# The project's global rules; the implement skill checks every change against
# them. Seeded when missing and NEVER overwritten -- not even by --reset, and
# deliberately not via should_seed. From the moment it exists the file is the
# project's own: its rules get added, reworded and amended there, and a reset
# that restored the template's copy would silently erase them.
if [[ ! -f "$TARGET/docs/invariants.md" ]]; then
  echo "Seeding docs/invariants.md..."
  mkdir -p "$TARGET/docs"
  cp "$SCRIPT_DIR/project_docs/invariants.md" "$TARGET/docs/"
fi

# --- jCodeMunch ---
# Runs on init, --reset and --reset-memory alike. Placed after settings.json is
# written so install re-applies its hooks on top of the freshly-seeded baseline;
# that is what makes --reset self-healing rather than a churn cycle.
echo "Configuring jCodeMunch..."
run_jcm_install

# --- Memory ---
if [[ $RESET_MEMORY -eq 1 ]]; then
  echo "Wiping auto memory..."
  shopt -s nullglob
  for m in "$HOME_CLAUDE"/projects/*/memory; do rm -rf "$m"; done
  shopt -u nullglob
fi

# --- .gitignore ---
# devcontainer-state/, .venv/ and each tech stack's gitignore lines are appended
# when the file lacks them, each as a whole line. post-create.sh builds .venv/ in
# every container. A file that does not end in a newline
# gets one first, so an appended line never joins the last one.
add_to_gitignore() {
  local line="$1" file="$TARGET/.gitignore"
  if [[ -f "$file" ]] && grep -qxF -- "$line" "$file"; then
    return 0
  fi
  if [[ -s "$file" ]] && [[ -n "$(tail -c 1 "$file")" ]]; then
    echo "" >> "$file"
  fi
  echo "Adding $line to .gitignore..."
  echo "$line" >> "$file"
}
add_to_gitignore "devcontainer-state/"
add_to_gitignore ".venv/"
for stack in ${RESOLVED_STACKS[@]+"${RESOLVED_STACKS[@]}"}; do
  [[ -f "$STACKS_SRC/$stack/gitignore" ]] || continue
  while IFS= read -r line; do
    [[ -n "$line" && "$line" != \#* ]] && add_to_gitignore "$line"
  done < "$STACKS_SRC/$stack/gitignore"
done

echo ""
echo "Done."
