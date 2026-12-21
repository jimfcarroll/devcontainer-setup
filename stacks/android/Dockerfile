# The Android SDK. The command-line tools zip comes from Google over HTTPS, from
# the address its download page gives. It is not checked against a pinned hash,
# because Google publishes neither a checksum nor a versioned file for it: the
# page names only commandlinetools-linux_latest.zip, which changes whenever
# Google releases. sdkmanager then installs the platform tools, the platform and
# the build tools. The SDK is owned by node so that Gradle can add packages to
# it without a rebuild.
ARG ANDROID_API=36
ARG ANDROID_BUILD_TOOLS=36.0.0
ENV ANDROID_HOME=/opt/android-sdk
ENV PATH=$PATH:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools
USER root
RUN mkdir -p "$ANDROID_HOME/cmdline-tools" && chown -R node:node "$ANDROID_HOME"
USER node
RUN cd /tmp \
  && curl -fsSLO "https://dl.google.com/android/repository/commandlinetools-linux_latest.zip" \
  && unzip -q commandlinetools-linux_latest.zip -d "$ANDROID_HOME/cmdline-tools" \
  && mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest" \
  && rm commandlinetools-linux_latest.zip \
  && yes | sdkmanager --licenses > /dev/null \
  && sdkmanager "platform-tools" "platforms;android-${ANDROID_API}" "build-tools;${ANDROID_BUILD_TOOLS}"
