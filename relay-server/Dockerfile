FROM golang:1.24-alpine AS builder
WORKDIR /src
COPY go.mod ./
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/bbm-relay ./cmd/server

FROM alpine:3.21
RUN adduser -D -H -u 10001 bbm && mkdir -p /data && chown bbm:bbm /data
USER bbm
VOLUME ["/data"]
ENV BBM_RELAY_ADDR=":8443" BBM_RELAY_DATA_DIR="/data"
COPY --from=builder /out/bbm-relay /usr/local/bin/bbm-relay
EXPOSE 8443
ENTRYPOINT ["/usr/local/bin/bbm-relay"]
