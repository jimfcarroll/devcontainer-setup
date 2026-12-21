# Gradle's user home, which holds the downloaded distribution and the
# dependency cache. It is kept in the workspace, which is bind-mounted from the
# host, so that it survives a rebuild of the container. The stack's gitignore
# keeps it out of git. Gradle itself is not installed: the project's wrapper,
# which the stack seeds when the project has none, downloads the version it
# names.
ENV GRADLE_USER_HOME=/workspace/.gradle-home
