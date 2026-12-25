# LinkedIn

Attach `images/linkedin-1200x627.png`. Put the link in the post or in the first comment, as you prefer.

**Image alt text:** A web server image you download in about 115 KB, compared with httpd:alpine at 20.9 MB and nginx:alpine at 28.8 MB. FLith v2.0.0 logo.

## Post

```text
How much web server does a small service actually need?

Compressed Docker images, linux/amd64:
▪️ nginx:alpine: 28.8 MB
▪️ httpd:alpine: 20.9 MB
▪️ FLith: 0.115 MB

Today we are releasing FLith v2.0.0, the project previously known as LITH. The F stands for Fordima / FomaDev.

It is an HTTP/1.1 server and reverse proxy written in standard C11. Two architecture decisions shape it:

1. The core depends only on the system C library. There is no OpenSSL or zlib to track, and the Docker image starts from scratch, with no shell and no package manager.

2. HTTPS is written in Rust, and it is optional. "make TLS=1" links rustls behind a small C API. TLS is the last place we wanted to manage memory by hand. If your load balancer already terminates TLS, leave the module out.

For operations, you get:
▪️ Round-robin load balancing, failover and health checks
▪️ Prometheus metrics and a JSON status endpoint
▪️ Rate limiting, Basic auth and slowloris protection
▪️ Graceful shutdown and a container health check

Nginx and Apache do far more: HTTP/2, a module ecosystem and decades of production use. If you need those, keep them. FLith is for internal tools, small sites, edge devices and containers where a small footprint matters.

Code and documentation: https://github.com/fomadev/flith

What is the smallest service you run behind a full-size web server?

#DevOps #SoftwareArchitecture #Docker #RustLang #CProgramming
```

**Source for the sizes:** Docker Hub, 25 December 2026, compressed size, `linux/amd64`. The FLith figure is the published 2.0.0 image (115,464 bytes; 129,140 bytes on `linux/arm64`), without the TLS module.
