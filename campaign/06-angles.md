# Communication angles

## 1. Footprint: "0.115 MB vs 28.8 MB"

The strongest angle, because anyone can check it. Compressed Docker images, `linux/amd64`, Docker Hub, 25 December 2026:

| Image | Download | Compared with FLith |
|---|---|---|
| FLith (2.0.0 image, no TLS) | 0.115 MB | 1× |
| `httpd:alpine` | 20.9 MB | ≈ 180× |
| `nginx:alpine` | 28.8 MB | ≈ 250× |

Compare download with download. On `linux/arm64`, FLith is a 129 KB download. The 360 KB figure is the unpacked `linux/amd64` image, so never set it against these numbers. Always add that Nginx and Apache do more.

## 2. Memory at idle and under load

Run the three containers with the same files, then record memory at idle, during the load test and one minute after it:

```bash
docker stats --no-stream
```

Measured so far for FLith 2.0.0: about 8.9 MiB at rest (Docker container, default configuration, 256 threads, 4 cores). Nginx and Apache have not been measured, so do not publish a comparison yet.

Executable sizes in v2.0.0: 148 KB on macOS (Apple Silicon), 337 KB on Windows, and 1.4 MB on Linux, where the C library is built in. Do not write "300 KB on every system".

## 3. Reproducible benchmark

```bash
wrk -t4 -c100 -d30s --latency http://localhost:8090/index.html
```

- Test a 1 KB file, a 100 KB file and a proxied route.
- Use the same machine, the same files, and access logs either on or off for all three servers.
- Run each test five times. Publish the median, the p99 latency, the configurations and the machine details.
- Publish the results where FLith loses too. Readers will find them anyway.

## 4. Demo videos

| Video | Length | Script |
|---|---|---|
| Zero to live site | 30 s | Show the file size, run `flith init`, then `flith start --dev`. Edit the HTML and the browser reloads. |
| Kill a backend | 45 s | Two backends behind FLith with requests running. Stop one and traffic continues. Restart it and `/__flith/status` shows it healthy again. |
| Add HTTPS | 60 s | Build with `make TLS=1`, set the certificate, run `flith check`, open the padlock. |

End each video on `branding/flith-logo-dark.png` for two seconds.

## 5. C and Rust together

For Hacker News, r/C_Programming, r/rust and Lobsters. Lead with the decision: hand-written C for the server, audited Rust for the cryptography. Suggested title: **"Show HN: FLith, a 300 KB web server in C11 with optional rustls HTTPS"**.

Do not call FLith "open source": the Fordima Public License restricts some uses. Say "source available", and expect licence questions.

## 6. The name

A short post showing LITH turning into the FLith logo, with one sentence on the F. Best on launch day, when it explains the new URLs.

## Suggested schedule

| Day | Action |
|---|---|
| D-1 | Publish the Docker image and draft release; test every link |
| D | GitHub release, press release, X post 1, LinkedIn |
| D+1 | Dev.to article, X post 4 |
| D+3 | Live reload video, X post 3 |
| D+7 | Benchmark and memory results, X post 2 |
| D+10 | Show HN, with the benchmark ready to answer questions |
