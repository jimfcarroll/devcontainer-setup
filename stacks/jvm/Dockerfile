# Eclipse Temurin's OpenJDK 21, from Adoptium's apt repository, because Debian
# 12 ships OpenJDK 17 only. apt checks the packages against Adoptium's signing
# key, which is fetched here and scoped to that one repository with signed-by.
# It is the full JDK, not a headless one, so that a desktop app can open a
# window through AWT. A build tool is not installed here; the gradle stack
# brings Gradle's wrapper.
USER root
RUN curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public \
       | gpg --dearmor -o /usr/share/keyrings/adoptium.gpg \
  && echo "deb [signed-by=/usr/share/keyrings/adoptium.gpg] https://packages.adoptium.net/artifactory/deb $(. /etc/os-release && echo "$VERSION_CODENAME") main" \
       > /etc/apt/sources.list.d/adoptium.list \
  && apt-get update \
  && apt-get install -y --no-install-recommends temurin-21-jdk \
  && rm -rf /var/lib/apt/lists/*
ENV JAVA_HOME=/usr/lib/jvm/temurin-21-jdk-amd64
USER node
