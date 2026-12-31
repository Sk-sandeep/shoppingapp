# Multi-stage production Dockerfile for Hollin Dart Shelf backend (Railway-ready).
# Build context must be the repository root (contains server/ and assets/).
# Note: Only explicit source/seed files are copied so server/.env, local orders.json,
# local SQL dumps, and local upload test files are never baked into the image.

# ------------------------------------------------------------------------------
# Stage 1: AOT-compile Shelf server and migration CLI
# ------------------------------------------------------------------------------
FROM dart:stable AS build

WORKDIR /app/server

# Cache pub dependencies before copying source.
COPY server/pubspec.yaml server/pubspec.lock ./
RUN dart pub get --enforce-lockfile

# Copy Dart server sources only (never copy .env or runtime data).
COPY server/bin ./bin
COPY server/lib ./lib
COPY server/server.dart ./server.dart

# Verify analysis? Kept fast & deterministic; compile both binaries AOT.
RUN mkdir -p /app/build \
 && dart compile exe bin/server.dart -o /app/build/hollin_server \
 && dart compile exe bin/migrate.dart -o /app/build/migrate

# ------------------------------------------------------------------------------
# Stage 2: Minimal Debian runtime image
# ------------------------------------------------------------------------------
FROM debian:bookworm-slim AS runtime

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app/server

# Compiled AOT binaries
COPY --from=build /app/build/hollin_server /app/server/bin/hollin_server
COPY --from=build /app/build/migrate /app/server/bin/migrate

# Admin panel UI, seed store config, and SQL schema/migrations
# (Note: repo uses server/store_config.json as the seed file; no store_config.default.json exists.)
COPY server/admin.html /app/server/admin.html
COPY server/store_config.json /app/server/store_config.json
COPY server/database/schema.sql /app/server/database/schema.sql
COPY server/database/seed.sql /app/server/database/seed.sql
COPY server/database/migrations /app/server/database/migrations

# Bundled product images used to populate a fresh persistent volume on first boot.
COPY assets/images /app/seed-assets/images
RUN rm -rf /app/seed-assets/images/uploads

# Runtime defaults. Override DATA_DIR and ASSETS_DIR on Railway to point at the
# mounted persistent volume (e.g. DATA_DIR=/data, ASSETS_DIR=/data/assets).
ENV PORT=8080 \
    HOST=0.0.0.0 \
    APP_ENV=production \
    DATA_DIR=/app/server \
    ASSETS_DIR=/app/assets

EXPOSE 8080

# Prepare volume directories before exec'ing the server so:
#  1. /assets/images/ static mount is always registered even on a fresh volume.
#  2. Bundled seed images are copied non-destructively into $ASSETS_DIR/images/.
#  3. api_router.dart's hardcoded /app/server/data/backups path points at $DATA_DIR/backups
#     when DATA_DIR is set to a persistent volume mount.
CMD ["sh", "-c", "DATA_DIR=\"${DATA_DIR%/}\"; ASSETS_DIR=\"${ASSETS_DIR%/}\"; mkdir -p \"$DATA_DIR\" \"$DATA_DIR/backups\" \"$ASSETS_DIR/images/uploads\" && if [ -d /app/seed-assets/images ]; then cp -rn /app/seed-assets/images/. \"$ASSETS_DIR/images/\" 2>/dev/null || true; fi && if [ \"$DATA_DIR\" != \"/app/server\" ]; then mkdir -p /app/server/data && if [ ! -e /app/server/data/backups ]; then ln -s \"$DATA_DIR/backups\" /app/server/data/backups; fi; fi && exec /app/server/bin/hollin_server"]
