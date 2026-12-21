# Sound through the host's PulseAudio server. Java Sound, and many other
# programs, talk to ALSA only, so ALSA's PulseAudio plugin carries their sound
# to the host's server, whose socket directory the stack's overlay mounts
# read-only at the same path it has on the host. alsa-utils is for checking the
# sound by hand, with speaker-test.
USER root
RUN apt-get update \
  && apt-get install -y --no-install-recommends libasound2-plugins alsa-utils \
  && rm -rf /var/lib/apt/lists/*
COPY --chown=root:root --chmod=0644 audio/asound.conf /etc/asound.conf
ENV PULSE_SERVER=unix:/run/user/1000/pulse/native
USER node
