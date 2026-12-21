# funcs_python.sh -- init.sh's JSON steps, written with python3.
#
# init.sh sources this file when jq is missing and python3 is installed, and
# sources funcs_jq.sh when jq is installed. The two files define the same
# functions with the same arguments, output and exit statuses, so a change to
# one must be made to the other as well.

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

# overlay_devcontainer_json TEMPLATE OUT OVERLAY...
# Writes OUT as the template's devcontainer.json with each overlay laid over it
# in turn: first each tech stack's devcontainer.<stack>.overlay.json, in stack
# order, and last the project's own
# .devcontainer/project-specific/devcontainer.overlay.json, which holds only
# what the project adds or changes. The values are combined by type:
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
# Exit status: 0 when OUT was written, 3 when every overlay is an empty object and
# nothing was written, and 1 when an overlay cannot be used. OUT is written to
# a temporary file and renamed, so a failure leaves the existing file as it was.
overlay_devcontainer_json() {
  python3 - "$@" <<'PY'
import json, os, sys

tpl_path, out_path, overlay_paths = sys.argv[1], sys.argv[2], sys.argv[3:]

LIFECYCLE = {
    "initializeCommand", "onCreateCommand", "updateContentCommand",
    "postCreateCommand", "postStartCommand", "postAttachCommand",
}

def fail(overlay_path, message):
    print(f"ERROR: {overlay_path}: {message}", file=sys.stderr)
    sys.exit(1)

def read_overlay(overlay_path):
    try:
        with open(overlay_path) as fh:
            overlay = json.load(fh)
    except json.JSONDecodeError as exc:
        fail(overlay_path, f"not valid JSON ({exc}). It must be strict JSON, with "
             "no comments and no trailing commas.")
    except OSError as exc:
        fail(overlay_path, str(exc))
    if not isinstance(overlay, dict):
        fail(overlay_path, "the top level must be a JSON object.")
    return overlay

overlays = [read_overlay(path) for path in overlay_paths]
if not any(overlays):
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

result = template
for overlay in overlays:
    result = combine(result, overlay)
tmp_path = out_path + ".tmp"
with open(tmp_path, "w") as fh:
    json.dump(result, fh, indent=2)
    fh.write("\n")
os.replace(tmp_path, out_path)
PY
}
