# openpush-server: build from the repository root.
#   docker build -f packages/openpush_server/Dockerfile -t openpush-server .
FROM dart:3.13.7 AS build
WORKDIR /src
COPY packages/openpush_protocol packages/openpush_protocol
COPY packages/openpush_cli packages/openpush_cli
COPY packages/openpush_server packages/openpush_server
WORKDIR /src/packages/openpush_server
RUN mkdir -p /out/data \
 && dart pub get --enforce-lockfile \
 && dart compile exe bin/server.dart -o /out/openpush-server

# No shell, no package manager: the Dart runtime files and one binary.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /out/openpush-server /app/openpush-server
COPY --from=build --chown=65532:65532 /out/data /data
USER 65532:65532
ENV PORT=8080 OPENPUSH_DATA_DIR=/data
EXPOSE 8080
VOLUME ["/data"]
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD ["/app/openpush-server", "healthcheck"]
ENTRYPOINT ["/app/openpush-server"]
