# Cadence's web app with its server. The workflow puts the files here first.
FROM gcr.io/distroless/cc-debian12:nonroot
ARG TARGETARCH
COPY cadence-server-$TARGETARCH /cadence-server
COPY web /web
ENV CADENCE_FILES=/web
EXPOSE 8080
ENTRYPOINT ["/cadence-server"]
