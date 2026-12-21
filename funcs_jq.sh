# funcs_jq.sh -- init.sh's JSON steps, written with jq.
#
# init.sh sources this file when jq is installed, and sources funcs_python.sh
# when jq is missing and python3 is installed. The two files define the same
# functions with the same arguments, output and exit statuses, so a change to
# one must be made to the other as well. Both write with an indent of two
# spaces and escape every character outside ASCII as \uXXXX, so either one
# writes the same bytes for the same input.

# merge_json TEMPLATE LIVE
# Template keys win; keys the template does not declare are preserved. That is
# what keeps user preferences (effortLevel, theme) across a --reset while the
# template still owns hooks, permissions, statusLine, and model.
#
# A LIVE file that is missing, empty or not valid JSON counts as an empty
# object. LIVE is rewritten in place, and only once the merge has succeeded.
merge_json() {
  local tpl="$1" live="$2" current merged
  current="$(jq -s 'if length == 1 then .[0] else error("not one value") end' "$live" 2>/dev/null)" \
    || current='{}'
  merged="$(jq -a --indent 2 -n --argjson live "$current" --slurpfile tpl "$tpl" '$live + $tpl[0]')" \
    || return 1
  printf '%s\n' "$merged" > "$live"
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
# An overlay must be strict JSON holding exactly one object, with no comments
# and no trailing commas, although devcontainer.json itself allows both.
#
# Exit status: 0 when OUT was written, 3 when every overlay is an empty object and
# nothing was written, and 1 when an overlay cannot be used. OUT is written to
# a temporary file and renamed, so a failure leaves the existing file as it was.
overlay_devcontainer_json() {
  local tpl="$1" out="$2" overlay count reason kind all_empty=1
  shift 2

  for overlay in "$@"; do
    if [[ ! -f "$overlay" || ! -r "$overlay" ]]; then
      echo "ERROR: $overlay: the file cannot be read." >&2
      return 1
    fi
    if ! count="$(jq -s 'length' "$overlay" 2>&1)"; then
      reason="$(printf '%s' "$count" | head -n 1 | sed 's/^jq: error[^:]*: //')"
      echo "ERROR: $overlay: not valid JSON ($reason). It must be strict JSON, with no comments and no trailing commas." >&2
      return 1
    fi
    if [[ "$count" != 1 ]]; then
      reason="it holds $count JSON values, not one"
      echo "ERROR: $overlay: not valid JSON ($reason). It must be strict JSON, with no comments and no trailing commas." >&2
      return 1
    fi
    kind="$(jq -r 'type' "$overlay")"
    if [[ "$kind" != object ]]; then
      echo "ERROR: $overlay: the top level must be a JSON object." >&2
      return 1
    fi
    [[ "$(jq 'length' "$overlay")" == 0 ]] || all_empty=0
  done
  [[ $all_empty -eq 1 ]] && return 3

  jq -a --indent 2 -s '
    def lifecycle:
      ["initializeCommand", "onCreateCommand", "updateContentCommand",
       "postCreateCommand", "postStartCommand", "postAttachCommand"];
    def combine($base; $over; $key):
      if ($key != null) and any(lifecycle[]; . == $key) then $over
      elif ($base | type) == "object" and ($over | type) == "object" then
        reduce ($over | keys_unsorted[]) as $k ($base;
          .[$k] = (if $base | has($k) then combine($base[$k]; $over[$k]; $k) else $over[$k] end))
      elif ($base | type) == "array" and ($over | type) == "array" then
        reduce $over[] as $item ($base; if any(.[]; . == $item) then . else . + [$item] end)
      else $over
      end;
    reduce .[1:][] as $overlay (.[0]; combine(.; $overlay; null))
  ' "$tpl" "$@" > "$out.tmp" || return 1
  mv "$out.tmp" "$out"
}
