# Stage 1: Build the application using Gradle
FROM eclipse-temurin:25-jdk-noble@sha256:4b8048a40721206a8880e8cd3a6a699fb3d94be4afb5c8ff587bbd8b303149a1 AS build
WORKDIR /app

# Copy the Gradle wrapper and configuration files
COPY gradlew .
COPY gradle gradle
COPY build.gradle .
COPY settings.gradle .

# Ensure the Gradle wrapper is executable
RUN chmod +x ./gradlew

# Download dependencies (this step will be cached unless build.gradle changes)
RUN ./gradlew dependencies --no-daemon || true

# Copy the source code
COPY src src

# Build the application (skipping tests for a faster build)
RUN ./gradlew clean bootJar -x test --no-daemon

# Stage 2: Create the production image
FROM eclipse-temurin:25-jre-noble@sha256:e1f573688f5faf6da5726c0edc3a52bfd8b160f512532ba3aa5a37a79d5c9ffb
WORKDIR /app

# La imagen noble del JRE no trae curl (lo usa el HEALTHCHECK). Parches del SO al construir:
# reconstruir_locales de srv3 reconstruye cada domingo con --pull.
RUN apt-get update && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

# Create a non-root user for better security in production
RUN groupadd -r spring && useradd -r -g spring spring

# Create data directory and set permissions for the H2 database
RUN mkdir -p /app/data && chown spring:spring /app/data

# Switch to the non-root user
USER spring:spring

# Copy the built JAR from the build stage
COPY --from=build --chown=spring:spring /app/build/libs/*.jar app.jar

# Define a volume for the H2 database data directory to persist data across container restarts
VOLUME /app/data

# Expose the application port
EXPOSE 8080

# Environment variables that can be overridden at runtime
ENV SPRING_PROFILES_ACTIVE=prod
ENV IGDB_CLIENT_ID=
ENV IGDB_CLIENT_SECRET=
ENV GGDEALS_API_KEY=
ENV GGDEALS_REGION=es

# Versión desplegada (la fija tools/desplegar.sh; /api/version la devuelve). Al final para no
# invalidar la caché de las capas anteriores en cada despliegue.
ARG APP_VERSION=sin-version
ARG APP_COMMIT=
ENV APP_VERSION=${APP_VERSION} \
    APP_COMMIT=${APP_COMMIT}

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8080/api/version || exit 1

# Run the application
ENTRYPOINT ["java", "-jar", "app.jar"]