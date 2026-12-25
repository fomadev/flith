---
title: "I wrote a C11 web server that ships as a 115 KB Docker image. Then I let Rust handle HTTPS."
published: false
description: "How FLith fits a reverse proxy, gzip, live reload and Prometheus metrics into one small binary, and why its TLS is written in Rust."
tags: c, rust, webdev, devops
cover_image: # upload images/devto-cover-1000x420.png
---

## Introduction (ready to publish)

Pull the official `nginx:alpine` image and you download about 29 MB. For a busy site with HTTP/2 and a dozen modules, that's a bargain. For a folder of HTML files and one `/api` route, it's a lot of machinery.

I wanted to know how small a useful web server could be. Not a toy that answers `Hello, world` and falls over on the first malformed header, but one with keep-alive, caching, gzip, Range requests, a load-balancing reverse proxy and metrics.

The answer came to a Docker image you download in 115 KB: a server written in C11 that uses only the system C library.

Then I needed HTTPS, and the plan stopped working. Writing your own gzip is a good weekend. Writing your own TLS is a good way to end up in a CVE. OpenSSL would have cost me the "no dependencies" rule, so I tried something else: keep the core in C and hand encryption to Rust.

This is the story of FLith v2.0.0, called LITH until this week.

## Outline

1. **What fits in a 115 KB image.** A tour of the modules in `src/`, and what is missing on purpose, such as HTTP/2.
2. **Parsing HTTP without trusting anyone.** Why FLith rejects a request that has both `Content-Length` and `Transfer-Encoding`, and how strict timeouts stop slowloris.
3. **Serving files quickly.** The LRU cache, compressing each file once, and `sendfile()` on Linux.
4. **gzip without zlib.** What a custom implementation gains and what it costs.
5. **A reverse proxy that survives a dead backend.** Round-robin, failover and the health check thread. *Demo: kill a backend during a load test.*
6. **Calling Rust from C.** The API in `tls/`, the `FlithStream` abstraction, and why the default build doesn't change.
7. **Live reload over WebSocket.** What happens between saving a file and the browser refreshing.
8. **What I measured.** Docker image: 115 KB to download on amd64, 129 KB on arm64, about 360 KB unpacked (amd64). Memory at rest: about 8.9 MiB. Then executable sizes and requests per second, with the commands to reproduce them.
9. **When to use Nginx instead.** An honest list.
10. **Try it.**

    ```bash
    flith init my-site
    cd my-site
    flith start --dev
    ```

**Closing question for the comments:** Which feature would you refuse to give up in a small web server?

![FLith icon](https://raw.githubusercontent.com/fomadev/flith/main/branding/flith-icon.png)
