#!/usr/bin/env bash
# clean-images.sh [--yes] PROJECT_DIR
#
# Makes the next plain "Rebuild Container" of PROJECT_DIR (the current directory
# by default) build everything without cache, the way "Rebuild Without Cache"
# would if it worked with this template's local base images. It is a tool of the
# template, run from the template's clone on the host against any project built
# from it, with VS Code's window for that project closed, as in:
#
#   ./clean-images.sh ~/src/kognas
#
# It removes, after listing them and asking:
#   1. The project's dev containers, found by the label the Dev Containers tool
#      puts on them, because an image a container uses cannot be removed.
#   2. The project's own images, vsc-<folder>-*, and the images those containers
#      ran.
#   3. The template's base image, devcontainer-base:<version>, the project's
#      stacks image, devcontainer-stacks:<version>-<stacks>, and every
#      devcontainer-base:project-* alias that points at either of them.
#   4. Docker's whole build cache, with docker builder prune --all. Without this,
#      ensure-base-image.sh rebuilds the missing images from cached layers, and
#      the result is as old as what was removed.
# Then it pulls the base image's own FROM images again, which is what --pull
# would have done.
#
# What it touches beyond this project: the base image and the build cache are
# shared. Other projects on the same template version lose their alias tag, which
# ensure-base-image.sh puts back on their next start, and their next build has no
# cache to reuse. Their containers keep running on the images they already have.
#
# It runs on whatever bash the host has, which on macOS is 3.2, so it avoids
# features newer than that.
set -euo pipefail

yes=0
project="."
while [ $# -gt 0 ]; do
    case "$1" in
        --yes|-y) yes=1; shift ;;
        -h|--help) awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *) project="$1"; shift ;;
    esac
done

fail() { echo "clean-images.sh: $*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || fail "docker is not on PATH."
project="$(cd "$project" && pwd)" || fail "$project is not a directory."
dc="$project/.devcontainer"
[ -f "$dc/conf.sh" ] || fail "$dc/conf.sh is missing, so $project is not set up by the template."

# The same names ensure-base-image.sh builds.
version="$(BASE_IMAGE_VERSION=""; . "$dc/conf.sh" && printf '%s' "$BASE_IMAGE_VERSION")" \
    || fail "$dc/conf.sh could not be sourced."
[ -n "$version" ] || fail "$dc/conf.sh does not set BASE_IMAGE_VERSION."
base="devcontainer-base:$version"
stacks_image=""
if [ -f "$dc/stacks/STACKS" ]; then
    stacks_image="devcontainer-stacks:$version-$(grep -v '^$' "$dc/stacks/STACKS" | paste -sd- -)"
fi

# Prints the ID of image $1, or nothing when there is no such image.
image_id() { docker image inspect --format '{{.Id}}' "$1" 2>/dev/null || true; }

# 1. The project's containers.
containers="$(docker ps -aq --filter "label=devcontainer.local_folder=$project")"

# 2. The project's images: the ones its containers ran, and vsc-<folder>-*.
folder="$(basename "$project" | tr '[:upper:]' '[:lower:]')"
project_images=""
for c in $containers; do
    project_images="$project_images $(docker inspect --format '{{.Image}}' "$c")"
done
for ref in $(docker images --format '{{.Repository}}:{{.Tag}}' --filter "reference=vsc-$folder-*"); do
    project_images="$project_images $ref"
done

# 3. The template's images and the aliases that point at them.
template_refs=""
template_ids=""
for ref in "$base" $stacks_image; do
    id="$(image_id "$ref")"
    [ -n "$id" ] || continue
    template_refs="$template_refs $ref"
    template_ids="$template_ids $id"
done
for ref in $(docker images --format '{{.Repository}}:{{.Tag}}' --filter "reference=devcontainer-base:project-*"); do
    id="$(image_id "$ref")"
    [ -n "$id" ] || continue
    case " $template_ids " in *" $id "*) template_refs="$template_refs $ref" ;; esac
done

# The FROM images of the template's base Dockerfile, pulled again at the end.
from_images="$(sed -n 's/^FROM[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$dc/Dockerfile")"

echo "Project: $project"
echo "Containers to remove:      ${containers:-none}" | tr '\n' ' '; echo
echo "Project images to remove: ${project_images:- none}"
echo "Template images and aliases to remove:${template_refs:- none}"
echo "Docker's whole build cache will be pruned."
echo "These images will be pulled again: $(echo $from_images)"
if [ "$yes" -eq 0 ]; then
    printf 'Go ahead? [y/N] '
    read -r answer
    case "$answer" in y|Y|yes) ;; *) echo "Nothing was changed."; exit 1 ;; esac
fi

for c in $containers; do
    docker rm -f "$c" >/dev/null && echo "Removed container $c."
done
for ref in $project_images $template_refs; do
    if docker image rm "$ref" >/dev/null 2>&1; then
        echo "Removed $ref."
    elif [ -n "$(image_id "$ref")" ]; then
        echo "WARNING: could not remove $ref. A container of another project may still use it." >&2
    fi
done
docker builder prune --all --force
for img in $from_images; do
    docker pull "$img"
done

echo ""
echo "Done. Open the project in VS Code and use plain Rebuild Container, not"
echo "Rebuild Without Cache, which still fails on the local base image."
