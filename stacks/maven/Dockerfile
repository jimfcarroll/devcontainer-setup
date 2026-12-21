# Apache Maven, installed as the mvn command. It comes from Maven Central rather
# than Debian, whose package is the older Maven 3.8.7, and the archive is checked
# against the SHA-512 that Maven Central publishes beside it, pinned here with the
# version. To move to a newer Maven, change both values together and bump
# BASE_IMAGE_VERSION in the template's conf.sh.
ARG MAVEN_VERSION=3.9.16
ARG MAVEN_SHA512=831a8591fe20c8243b1dbe7d71e3244f31d1665b0804b2e825e38cbbe5ce0cafb8338851f90780735568773e0a6cd07bbec107cda0b896b008b861075358b6f6
USER root
RUN cd /tmp \
  && curl -fsSLO "https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/${MAVEN_VERSION}/apache-maven-${MAVEN_VERSION}-bin.tar.gz" \
  && echo "${MAVEN_SHA512}  apache-maven-${MAVEN_VERSION}-bin.tar.gz" | sha512sum -c - \
  && tar -xzf "apache-maven-${MAVEN_VERSION}-bin.tar.gz" -C /opt \
  && ln -s "/opt/apache-maven-${MAVEN_VERSION}" /opt/maven \
  && ln -s /opt/maven/bin/mvn /usr/local/bin/mvn \
  && rm "apache-maven-${MAVEN_VERSION}-bin.tar.gz"
ENV MAVEN_HOME=/opt/maven

# Maven's global settings, which put its local repository in the workspace, so
# that downloaded dependencies survive a rebuild of the container. The stack's
# gitignore keeps that directory out of git.
COPY --chown=root:root --chmod=0644 maven/settings.xml /opt/maven/conf/settings.xml
USER node
