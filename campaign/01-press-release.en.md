<p align="center"><img src="../branding/flith-logo-light.png" alt="FLith" width="420"></p>

# LITH becomes FLith: version 2.0.0 adds native HTTPS to a web server shipped as a 115 KB Docker image

**Kinshasa, DRC, 25 December 2026.** FomaDev today releases FLith v2.0.0, a lightweight HTTP/1.1 web server and reverse proxy written in standard C11. This version gives the project a new name and adds native HTTPS through an optional Rust module.

## Why the name changes

Until now the project was called LITH. It becomes **FLith**: the F stands for Fordima / FomaDev, the team behind the project, and "Lith" keeps the original name. The new logo shows an F cut from stone, with a green keystone.

FLith is the same project with the same maintainers. The code now lives at [github.com/fomadev/flith](https://github.com/fomadev/flith).

## What is new in v2.0.0

**Native HTTPS, as a build option.** Running `make TLS=1` adds a small Rust module based on rustls. It supports TLS 1.2 and 1.3, session resumption, HTTP to HTTPS redirects and HSTS. Static files, gzip, Range requests, the reverse proxy and live reload all work over HTTPS.

**The default build stays pure C.** Without `TLS=1`, FLith needs only the system C library: no OpenSSL, no zlib. With it, the Rust libraries are linked statically into the executable.

**Better proxying behind HTTPS.** Backends now receive the correct `X-Forwarded-Proto` header when a visitor arrives over HTTPS.

**Official Docker images.** Images for `linux/amd64` and `linux/arm64` are built and tested for every release.

## What FLith already does

- **Reverse proxy:** round-robin load balancing, automatic failover and backend health checks.
- **Static files:** in-memory LRU cache, built-in gzip, `sendfile()` on Linux, and Range requests for video and resumed downloads.
- **Development mode:** `flith start --dev` reloads the browser over WebSocket whenever a file changes.
- **Monitoring:** Prometheus metrics at `/__flith/metrics` and a JSON status page at `/__flith/status`.
- **Protection:** strict read timeouts against slowloris attacks, per-IP rate limiting, Basic authentication and path traversal checks.

The Docker image, built from `scratch`, is a 115 KB download on `linux/amd64` (129 KB on `linux/arm64`) and takes about 360 KB once unpacked on `linux/amd64`. At rest, the container uses about 8.9 MiB of memory. The standard executable is 148 KB on macOS, 337 KB on Windows and 1.4 MB on Linux, where the C library is built in. FLith runs on Windows, Linux and macOS; the prebuilt macOS executable is for Apple Silicon.

## Availability

FLith v2.0.0 is available from [GitHub Releases](https://github.com/fomadev/flith/releases). Prebuilt executables and Docker images use the standard build; HTTPS currently requires building from source with `make TLS=1`.

The source code is public under the Fordima Public License. Using the compiled executables is free, including in companies. Commercial redistribution and some other uses require authorization; the LICENSE file gives the exact terms.

**About FomaDev.** FomaDev develops FLith and is part of Fordima. FomaDev is an independent software publisher and lab based in Kinshasa, dedicated to building lightweight, high-performance infrastructure, database and development tools.

**Contact:** [github.com/fomadev/flith/issues](https://github.com/fomadev/flith/issues)
