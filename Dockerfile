# syntax=docker/dockerfile:1

FROM golang:1.26-alpine AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /out/coffer .

FROM scratch
WORKDIR /data
COPY --from=build /out/coffer /coffer
EXPOSE 6379
ENTRYPOINT ["/coffer"]
