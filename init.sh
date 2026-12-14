#!/usr/bin/env bash
set -euo pipefail

# init.sh — Initialize or reset a project's devcontainer setup.
#
# Usage: init.sh [--reset] [--reset-memory] TARGET_PROJECT_DIR
#   --reset         overwrite baseline files even if they exist
#   --reset-memory  also wipe auto memory (destructive)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESET=0
RESET_MEMORY=0
TARGET=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --reset)        RESET=1; shift ;;
    --reset-memory) RESET_MEMORY=1; shift ;;
    -h|--help)      echo "Usage: init.sh [--reset] [--reset-memory] TARGET_DIR"; exit 0 ;;
    *)              TARGET="$1"; shift ;;
  esac
done

[[ -z "$TARGET" ]] && { echo "ERROR: target project directory required"; exit 1; }
[[ -d "$TARGET" ]] || { echo "ERROR: $TARGET is not a directory"; exit 1; }
TARGET="$(cd "$TARGET" && pwd)"

DEVCONTAINER="$TARGET/.devcontainer"
STATE="$TARGET/devcontainer-state"
HOME_CLAUDE="$STATE/claude/.claude"
PROJ_CLAUDE="$TARGET/.claude"

should_seed() { [[ $RESET -eq 1 ]] || [[ ! -f "$1" ]]; }

# merge_json TEMPLATE LIVE
# Template keys win; keys the template does not declare are preserved. That is
# what keeps user preferences (effortLevel, theme) across a --reset while the
# template still owns hooks, permissions, statusLine, and model.
merge_json() {
  python3 - "$1" "$2" <<'PY'
import json, sys
tpl, live = sys.argv[1], sys.argv[2]
template = json.load(open(tpl))
try:
    merged = json.load(open(live))
except Exception:
    merged = {}
merged.update(template)
with open(live, "w") as fh:
    json.dump(merged, fh, indent=2)
    fh.write("\n")
PY
}

# overlay_devcontainer_json TEMPLATE OVERLAY OUT
# Writes OUT as the template's devcontainer.json with the project's overlay laid
# over it. The overlay is .devcontainer/project-specific/devcontainer.overlay.json, and
# it holds only what the project adds or changes. The values are combined by
# type:
#   - An object over an object is merged key by key, by these same rules.
#   - An array over an array has the overlay's entries appended, and an entry
#     the template already has is skipped. So "mounts", "runArgs" and the
#     extension list grow, and a second run adds nothing twice.
#   - A lifecycle command is replaced whole, even when both sides are arrays.
#     An array there is one command's argument list, and appending to it would
#     build a different command, not add a second one.
#   - Anything else takes the overlay's value.
#
# The overlay is read with Python's json module, so it must be strict JSON, with
# no comments and no trailing commas, although devcontainer.json itself allows
# both. The template's copy is kept strict for the same reason.
#
# Exit status: 0 when OUT was written, 3 when the overlay is an empty object and
# nothing was written, and 1 when the overlay cannot be used. OUT is written to
# a temporary file and renamed, so a failure leaves the existing file as it was.
overlay_devcontainer_json() {
  python3 - "$1" "$2" "$3" <<'PY'
import json, os, sys

tpl_path, overlay_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]

LIFECYCLE = {
    "initializeCommand", "onCreateCommand", "updateContentCommand",
    "postCreateCommand", "postStartCommand", "postAttachCommand",
}

def fail(message):
    print(f"ERROR: {overlay_path}: {message}", file=sys.stderr)
    sys.exit(1)

try:
    with open(overlay_path) as fh:
        overlay = json.load(fh)
except json.JSONDecodeError as exc:
    fail(f"not valid JSON ({exc}). It must be strict JSON, with no comments "
         "and no trailing commas.")
except OSError as exc:
    fail(str(exc))

if not isinstance(overlay, dict):
    fail("the top level must be a JSON object.")
if not overlay:
    sys.exit(3)

with open(tpl_path) as fh:
    template = json.load(fh)

def combine(base, over, key=None):
    if key in LIFECYCLE:
        return over
    if isinstance(base, dict) and isinstance(over, dict):
        merged = dict(base)
        for name, value in over.items():
            merged[name] = combine(base[name], value, name) if name in base else value
        return merged
    if isinstance(base, list) and isinstance(over, list):
        merged = list(base)
        for item in over:
            if item not in merged:
                merged.append(item)
        return merged
    return over

result = combine(template, overlay)
tmp_path = out_path + ".tmp"
with open(tmp_path, "w") as fh:
    json.dump(result, fh, indent=2)
    fh.write("\n")
os.replace(tmp_path, out_path)
PY
}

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
  "$DEVCONTAINER/project-specific/devcontainer.overlay.json" \
  "$DEVCONTAINER/devcontainer.json" || overlay_rc=$?
case "$overlay_rc" in
  0)
    echo "  Wrote devcontainer.json from the template and project-specific/devcontainer.overlay.json."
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
if [[ ! -f "$TARGET/.gitignore" ]] || ! grep -q "devcontainer-state/" "$TARGET/.gitignore"; then
  echo "Adding devcontainer-state/ to .gitignore..."
  echo "devcontainer-state/" >> "$TARGET/.gitignore"
fi

echo ""
echo "Done."
