FROM golang:1.24-alpine AS builder

WORKDIR /src

RUN apk add --no-cache ca-certificates git

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/gameforge-server ./cmd/server

FROM alpine:3.21

RUN apk add --no-cache ca-certificates tzdata wget && \
    mkdir -p /app/data/servers /app/data/backups

WORKDIR /app
COPY --from=builder /out/gameforge-server /app/gameforge-server

ENV PORT=8080 \
    DATA_DIR=/app/data \
    RUNTIME_MODE=auto \
    PUBLIC_HOST=127.0.0.1 \
    DOCKER_SOCK=/var/run/docker.sock

EXPOSE 8080

VOLUME ["/app/data"]

CMD ["/app/gameforge-server"]
