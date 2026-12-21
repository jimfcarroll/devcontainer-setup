# Gradle itself. The wrapper asks services.gradle.org for the distribution named
# in gradle/wrapper/gradle-wrapper.properties. The zip redirects to a GitHub
# release, whose bytes come from release-assets.githubusercontent.com, and the
# checksum files redirect to downloads.gradle.org.
FIREWALL_ALLOWED_DOMAINS+=("services.gradle.org" "downloads.gradle.org" "release-assets.githubusercontent.com")

# The Gradle Plugin Portal, which serves plugin markers itself and redirects
# each plugin's POM and jar to plugins-artifacts.gradle.org.
FIREWALL_ALLOWED_DOMAINS+=("plugins.gradle.org" "plugins-artifacts.gradle.org")
