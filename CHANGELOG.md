# Changelog

All notable changes to FLith (called LITH before 2.0.0) are listed here.
The project follows [semantic versioning](https://semver.org/): `MAJOR.MINOR.PATCH`.

## [Unreleased]

## [2.0.0] - 2026-12-25

### Security
- `/__flith/echo` no longer sends bytes from the server's memory when the
  `Content-Type` header is very long.
- `AUTH` can no longer be bypassed by writing the path differently
  (`//admin/`, `/./admin/`, `/%2fadmin/`, or `/ADMIN/` and short names such as
  `GIT~1` on Windows). Paths are normalized before `AUTH` and `PROXY` are
  applied, and `AUTH` prefixes now ignore case.
- Requests with a bare CR or LF, or another control character, in their headers
  are rejected (400). They allowed request smuggling through the proxy.
- `REQUEST_TIMEOUT` now applies to clients that send one byte at a time, in the
  headers or in the body. Such clients could hold every thread. A slow upload is
  still accepted as long as it averages 1 KB/s.
- Fixed a stack overflow in the proxy on Linux and macOS when more than 1,024
  file descriptors are open.
- HTTPS: data sent after the TLS closing message no longer keeps a thread
  looping at 100% CPU.
- A backend response with a NUL byte in its headers now gives a 502 instead of
  an endless loop.

### Fixed
- `flith start -d` waits until the server is listening. If it cannot start (port
  already in use, for example), it prints the reason and exits with code 1
  instead of announcing a success.
- Proxy: requests with `Upgrade: h2c` (`curl --http2`) are answered over
  HTTP/1.1 instead of being refused with a 501. Only WebSocket is refused.
- Proxy: interim responses (`100`, `103 Early Hints`) are no longer taken for
  the final response.
- Proxy: a request from an HTTP/1.0 client is sent to the backend as HTTP/1.0,
  so the client no longer receives a chunked body it cannot read.

### Breaking changes
- **LITH is now FLith.** The F stands for Fordima / FomaDev. There are no
  aliases for the old names:

  | | 1.0.0 | 2.0.0 |
  |---|---|---|
  | Command | `lith` | `flith` |
  | Default configuration file | `lith.conf` | `flith.conf` |
  | Default PID and log files | `lith.pid`, `lith.log` | `flith.pid`, `flith.log` |
  | Internal routes | `/__lith/*` | `/__flith/*` |
  | Prometheus metrics | `lith_*` | `flith_*` |
  | `Server` header | `LITH/1.0.0` | `FLith/2.0.0` |
  | Docker image | `fomadev0/lith` | `fomadev0/flith` |
  | Repository | `fomadev/lith` | `fomadev/flith` |

  To upgrade, rename your configuration file, then update your service scripts,
  health probes, Prometheus targets, dashboards and alerts. The configuration
  keys are unchanged.

### Added
- New logo and icon (`branding/`).
- Compiler protections are on by default: stack canaries, `_FORTIFY_SOURCE`,
  PIE (static executables included), read-only GOT, and ASLR/DEP flags on
  Windows. `make HARDEN=0` turns them off for old compilers.
- `make fuzz`: fuzzing of the HTTP parser under sanitizers, also run by the CI.
- `scripts/bench.sh`: size, start-up time, memory, throughput and latency, alone
  or compared with another executable.
- Pinned build tools: Rust version for `make TLS=1` (`tls/rust-toolchain.toml`)
  and Alpine 3.25.1, by digest, for the Docker image (3.20 is no longer
  maintained).
- **Native HTTPS, as a build option**: `make TLS=1`. Encryption is handled by a
  small Rust module (`tls/`, **rustls** library, *ring* crypto provider) built
  as a static library and called through a minimal C API (`tls/flith_tls.h`).
  Without `TLS=1`, the executable stays 100% C with no dependencies, and its
  behavior is unchanged.
- New configuration keys: `TLS_PORT` (HTTPS port, in addition to `PORT`),
  `TLS_CERT` / `TLS_KEY` (PEM certificate and key), `TLS_REDIRECT`
  (`301`/`308` redirect from HTTP to HTTPS, except `/__flith/health` and
  `/.well-known/acme-challenge/`) and `HSTS` (`Strict-Transport-Security`).
- TLS 1.2 and 1.3, ALPN `http/1.1`, session resumption; every feature
  (files, gzip, Range, keep-alive, proxy, live reload over `wss://`,
  statistics) works over HTTPS, with the same anti-slowloris timeouts,
  handshake included.
- `flith check` actually loads the certificate and key and explains errors;
  an executable built without HTTPS rejects `TLS_PORT` instead of ignoring it.
- HTTPS integration tests (self-signed certificate generated on the fly, never
  stored in the repository), unit tests for the configuration and the proxy;
  CI builds and tests `make TLS=1` on Linux (with sanitizers) and Windows.
- New integration tests: suffix Range, If-Modified-Since, CORS preflight,
  live reload frame after a file change, `RATE_LIMIT` and `Retry-After`,
  `STATUS_AUTH`, `CSP`, `CACHE_CONTROL`, `LOG_FILE`.
- `make distclean` also removes the Rust build.
- Official Docker image on Docker Hub, **`fomadev0/flith`**, for `linux/amd64`
  and `linux/arm64`: every `v*` tag builds and tests it, pushes the
  `X.Y.Z`, `X.Y` and `latest` tags, then adds the `docker pull` command to the
  GitHub Release notes. Pre-releases (`v2.1.0-rc.1`) only get their exact tag.

### Changed
- `THREADS=0` (automatic) now starts at least 256 threads (it was 16 to 128). Each
  open connection uses one thread, so a few dozen slow or idle clients could make
  every other visitor wait. If the system allows fewer threads (`pids_limit` of a
  container...), FLith starts with what it gets and logs a warning. `MAX_BODY_SIZE`
  now deserves attention on small machines: see chapter 7.6 of the documentation.
- Reverse proxy: `X-Forwarded-Proto` is `https` when the visitor came in over
  HTTPS (it was always `http` before).
- Internal: all I/O of a client connection goes through `FlithStream`
  (`src/tls.c`), which picks between the raw socket and the TLS session.
- Switching between `make` and `make TLS=1` relinks without `make clean`;
  TLS objects are stored in `build/tls/`.
- Documentation (README, DOCUMENTATION, CONTRIBUTING, CHANGELOG) translated to English.

## [1.0.0] - 2026-10-18

First stable release. The engine was fully restructured into independent
modules, tested on Windows, Linux and macOS, still with no external
dependencies.

### HTTP server
- Strict HTTP/1.0 and HTTP/1.1 parser: methods, headers (64 max, 16 KB max),
  `Host` required in 1.1, `%XX` decoding, rejection of ambiguous requests
  (`Content-Length` + `Transfer-Encoding`, duplicated headers, line folding).
- Keep-alive, pipelining, `Expect: 100-continue`, request bodies up to `MAX_BODY_SIZE`.
- Precise error codes: 400, 401, 403, 404, 405, 408, 411, 413, 414, 416, 429, 431, 501, 502, 503, 504, 505.
- Automatically sized thread pool, bounded queue (`MAX_PENDING`),
  idle connections released under heavy load.
- Graceful shutdown on Ctrl+C / `SIGTERM` / `docker stop`.
- IPv4 and IPv6 listening (`HOST=::`).

### Static files
- Chunked sending (files of any size), `sendfile()` on Linux.
- `ETag` / `Last-Modified` and `304 Not Modified` responses.
- `Range` partial requests (video/audio playback, download resume).
- Built-in gzip compression (custom implementation, no zlib).
- LRU in-memory cache with automatic reload of modified files.
- 40 MIME types, accented (UTF-8) file names, including on Windows.
- Directory listing (`AUTO_INDEX`), single-page application mode
  (`SPA_FALLBACK`), custom error pages (`public/404.html`...).

### Security
- Path traversal protection (including encoded forms and Windows pitfalls).
- Hidden files (`.env`, `.git`...) invisible by default.
- Security headers, configurable `Content-Security-Policy` and CORS.
- Per-IP rate limiting (`RATE_LIMIT`, 429 response).
- Per-path HTTP Basic authentication (`AUTH`).
- Anti-slowloris protection (strict read timeouts).

### Advanced features
- Reverse proxy (`PROXY`) with round-robin load balancing,
  automatic failover and periodic backend health checks.
- WebSocket (RFC 6455) and automatic browser reload (`--dev`).
- Monitoring: `/__lith/health`, `/__lith/status` (JSON), `/__lith/metrics` (Prometheus).
- Access log, log levels, log file.

### Tooling
- New command line: `start`, `stop`, `init`, `check`, `health`, `version`, `help`.
- Daemon mode with PID file (Linux/macOS).
- "scratch" Docker image of about 330 KB with health check.
- Unit tests (`make test`) and integration tests (`make integration`),
  continuous integration on Linux/macOS/Windows/Docker with sanitizers.
- Complete beginner-friendly documentation: `DOCUMENTATION.md`.
