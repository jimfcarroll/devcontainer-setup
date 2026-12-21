# What a desktop GUI needs to open a window over VS Code's forwarded X
# connection.
#   - libgl1 and libgl1-mesa-dri are for Skia, which Compose renders with and
#     which fails to load without libGL.so.1. The Mesa drivers let it render in
#     software when the container has no GPU.
#   - libxi6, libxrender1, libxtst6 and libxcursor1 are X11 libraries that AWT
#     loads and that the base image does not already bring.
#   - x11-utils is for checking the display by hand, with xdpyinfo and xwininfo.
# The host has to admit the forwarded clients once per login, with:
#   xhost +SI:localuser:$(id -un)
USER root
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
       libgl1 libgl1-mesa-dri \
       libxi6 libxrender1 libxtst6 libxcursor1 \
       x11-utils \
  && rm -rf /var/lib/apt/lists/*

# Skia hangs while it creates an OpenGL context over VS Code's forwarded X
# connection, and the window then never appears. Its software renderer needs no
# OpenGL.
ENV SKIKO_RENDER_API=SOFTWARE
USER node
