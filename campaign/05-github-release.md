<!-- Title: FLith v2.0.0: new name, native HTTPS    Tag: v2.0.0 -->
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/fomadev/flith/main/branding/flith-logo-dark.png">
    <img src="https://raw.githubusercontent.com/fomadev/flith/main/branding/flith-logo-light.png" alt="FLith" width="420">
  </picture>
</p>

**LITH is now FLith.** This release changes the name and adds native HTTPS as a build option. The F stands for Fordima / FomaDev.

## ⚠️ Breaking changes

The rename affects commands, files and URLs:

| | v1.0.0 | v2.0.0 |
|---|---|---|
| Command | `lith` | `flith` |
| Default configuration file | `lith.conf` | `flith.conf` |
| Default PID and log files | `lith.pid`, `lith.log` | `flith.pid`, `flith.log` |
| Internal routes | `/__lith/*` | `/__flith/*` |
| Prometheus metric names | `lith_*` | `flith_*` |
| `Server` header | `LITH/1.0.0` | `FLith/2.0.0` |
| Docker image | `fomadev0/lith` | `fomadev0/flith` |
| Repository | `fomadev/lith` | `fomadev/flith` |

**To upgrade:** rename your configuration file, then update your service scripts, health probes, Prometheus targets, dashboards and alerts. The configuration keys are unchanged.

## Security

These defects affect 1.0.0. **Upgrading is recommended**, especially if your server is reachable from the Internet or uses `AUTH` or `PROXY`.

- **`AUTH` bypass:** a protected path could be reached by writing it differently (`//admin/`, `/./admin/`, `/%2fadmin/`, or `/ADMIN/` on Windows).
- **Memory disclosure:** the internal `echo` route (`/__lith/echo` in 1.0.0) could return bytes from the server memory when the `Content-Type` header was very long.
- **Request smuggling:** headers containing a bare CR, LF or another control character are now rejected with a 400.
- **Slowloris:** `REQUEST_TIMEOUT` now also applies to clients that send one byte at a time, in the headers or in the body.
- **Stack overflow in the proxy** (`select()`) on Linux and macOS when more than 1,024 file descriptors were open.
- **HTTPS builds:** data sent after the TLS closing message could keep a thread looping at 100% CPU.

The [changelog](https://github.com/fomadev/flith/blob/v2.0.0/CHANGELOG.md) has the full list.

## Added

- **Native HTTPS** with `make TLS=1`, through a Rust module based on rustls. Supports TLS 1.2 and 1.3, ALPN `http/1.1` and session resumption.
- New settings: `TLS_PORT`, `TLS_CERT`, `TLS_KEY`, `TLS_REDIRECT` and `HSTS`.
- `flith check` loads the certificate and key and explains any error.
- Official Docker images for `linux/amd64` and `linux/arm64`.
- Integration tests for HTTPS, Range requests, CORS, live reload, rate limiting and more.

## Changed

- The reverse proxy sends `X-Forwarded-Proto: https` when the visitor uses HTTPS.
- You can switch between `make` and `make TLS=1` without running `make clean`.
- `make distclean` also removes the Rust build.
- The documentation is now in English.

The default build is still pure C11 with no external dependencies.

## Install

Download the archive for your system below, or use Docker. The macOS executable is for Apple Silicon; on an Intel Mac, build from source or use Docker.

```bash
docker run -p 8090:8090 -v "$PWD/public:/srv/public:ro" fomadev0/flith:2.0.0
```

The Docker image is a 115 KB download on `linux/amd64` (129 KB on `linux/arm64`), about 360 KB unpacked on `linux/amd64`. The container uses about 8.9 MiB of memory at rest.

The archives and Docker images do not include HTTPS. To enable it, install Rust and build from source:

```bash
git clone --branch v2.0.0 https://github.com/fomadev/flith.git
cd flith
make TLS=1
```

**Full changelog:** https://github.com/fomadev/flith/compare/v1.0.0...v2.0.0
