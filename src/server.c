/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * server.c — Écoute réseau, pool de threads et cycle de vie d'une connexion.
 *
 *   thread principal : accept() --> file d'attente FIFO --> N threads de travail
 *
 * Chaque thread de travail prend une connexion, lit les requêtes (keep-alive
 * et pipelining HTTP/1.1 gérés), les confie au routeur, puis passe à la suivante.
 */

#include "server.h"
#include "cache.h"
#include "config.h"
#include "daemon.h"
#include "handlers.h"
#include "logger.h"
#include "metrics.h"
#include "proxy.h"
#include "websocket.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <pthread.h>
#include <stdatomic.h>

#define POLL_SLICE_MS     500
#define WORKER_STACK_SIZE (512 * 1024)
/* Chaque connexion ouverte, même inactive ou lente, occupe un thread : avec un pool trop petit,
 * quelques dizaines de clients suffisent à faire attendre tous les autres. */
#define AUTO_THREADS_MIN  256
#define AUTO_THREADS_MAX  512
#define THREAD_RESERVE    16
#define BODY_MIN_RATE     1024    /* octets/s : débit minimal d'un envoi après REQUEST_TIMEOUT */
#define STOP_GRACE_MS     1000    /* à l'arrêt : temps laissé pour finir d'envoyer les en-têtes */
#define STOP_BODY_MS      5000    /* à l'arrêt : temps laissé pour finir d'envoyer le corps */

typedef struct Job {
    socket_t    sock;
    char        ip[64];
    bool        tls;            /* acceptée sur TLS_PORT */
    struct Job *next;
} Job;

static struct {
    Job            *head;
    Job            *tail;
    pthread_mutex_t mu;
    pthread_cond_t  cond;
    bool            shutdown;
    pthread_t      *threads;
    int             nthreads;
    int             limit;      /* les threads d'indice >= limit se terminent (voir pool_start) */
} P;

static atomic_int g_stop;
static atomic_int g_queue_size;

void server_request_stop(void) { atomic_store(&g_stop, 1); }
bool server_stopping(void)     { return atomic_load(&g_stop) != 0; }
bool server_is_busy(void)      { return atomic_load(&g_queue_size) > 0; }

/* ---------------------------------------------------------------------- */
/* Journal d'accès                                                         */
/* ---------------------------------------------------------------------- */

static void sanitize(const char *in, char *out, size_t size) {
    size_t o = 0;
    for (const char *p = in; p && *p && o + 1 < size; p++)
        out[o++] = (*p == '"' || (unsigned char)*p < 0x20) ? '\'' : *p;
    out[o] = '\0';
}

static void log_access(const FlithConn *c, const HttpRequest *req, uint64_t t0) {
    uint64_t dur = flith_now_ms() - t0;
    metrics_record_request(c->status, c->bytes_sent, dur);
    if (!g_config.access_log) return;

    char target[512], ua[256];
    sanitize(req && req->target ? req->target : "-", target, sizeof(target));
    sanitize(req ? http_header_get(req, "User-Agent") : NULL, ua, sizeof(ua));
    char line[1024];
    snprintf(line, sizeof(line), "%s \"%s %s HTTP/1.%d\" %d %lld %llums \"%s\"",
             c->ip, req ? req->method : "-", target, req ? req->version_minor : 1,
             c->status, c->bytes_sent, (unsigned long long)dur, ua[0] ? ua : "-");
    flith_log_access(line);
}

/* ---------------------------------------------------------------------- */
/* Traitement d'une connexion                                              */
/* ---------------------------------------------------------------------- */

static long find_header_end(const char *buf, size_t len, size_t from) {
    for (size_t i = from; i + 3 < len; i++)
        if (buf[i] == '\r' && buf[i + 1] == '\n' && buf[i + 2] == '\r' && buf[i + 3] == '\n') return (long)i;
    return -1;
}

/*
 * Le corps arrive-t-il trop lentement ? Une limite d'inactivité ne suffit pas : un octet
 * de temps en temps la repousserait sans fin. On exige donc aussi un débit moyen minimal,
 * qui laisse passer les gros envois sur une connexion lente.
 */
static bool body_too_slow(uint64_t now, uint64_t start, uint64_t last_activity, size_t received) {
    uint64_t limit = (uint64_t)g_config.request_timeout * 1000;
    return now - last_activity >= limit ||
           now - start >= limit + (uint64_t)received * 1000 / BODY_MIN_RATE;
}

static void handle_connection(socket_t sock, const char *ip, bool tls) {
    metrics_conn_open();
    flith_socket_set_recv_timeout(sock, POLL_SLICE_MS);
    flith_socket_set_send_timeout(sock, 30000);
    int one = 1;
    setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, sizeof(one));

    FlithConn c;
    memset(&c, 0, sizeof(c));
    c.io.sock = sock;
    c.io.tls = NULL;
    snprintf(c.ip, sizeof(c.ip), "%s", ip);

    /* HTTPS : la poignée de main TLS se déroule pendant la lecture de la première requête. */
    if (tls && flith_stream_start_tls(&c.io) != 0) {
        flith_log(LOG_WARN, "HTTPS : impossible de démarrer une session TLS pour %s", c.ip);
        flith_stream_close(&c.io, false);
        metrics_conn_close();
        return;
    }

    char *buf = (char *)malloc(HTTP_MAX_HEADER_BYTES + 1);
    size_t have = 0;
    bool linger = false;

    while (buf) {
        /* ---- 1. Attendre un bloc d'en-têtes complet ---- */
        uint64_t wait_start = flith_now_ms();
        uint64_t first_byte = have ? wait_start : 0;
        long hdr_end = -1;
        size_t scan_from = 0;
        int idle_limit = (c.requests_served > 0 ? g_config.keepalive_timeout : g_config.request_timeout) * 1000;

        for (;;) {
            while (have >= 2 && buf[0] == '\r' && buf[1] == '\n') {   /* CRLF parasites entre requêtes */
                memmove(buf, buf + 2, have - 2);
                have -= 2;
                scan_from = 0;
            }
            hdr_end = find_header_end(buf, have, scan_from);
            if (hdr_end >= 0) break;
            if (have >= HTTP_MAX_HEADER_BYTES) {
                c.req = NULL;
                c.headers_sent = false;
                resp_error(&c, 431, NULL);
                log_access(&c, NULL, flith_now_ms());
                linger = true;
                goto done;
            }
            scan_from = have > 3 ? have - 3 : 0;

            /* Contrôlé à chaque tour, même quand des octets arrivent : sinon un client qui
             * envoie un octet de temps en temps garderait ce thread indéfiniment. */
            uint64_t now = flith_now_ms();
            uint64_t limit = have ? (uint64_t)g_config.request_timeout * 1000 : (uint64_t)idle_limit;
            if (server_stopping() && limit > STOP_GRACE_MS) limit = STOP_GRACE_MS;
            if (now - (have ? first_byte : wait_start) >= limit) {
                if (have == 0) goto done;
                c.req = NULL;
                c.headers_sent = false;
                resp_error(&c, 408, NULL);
                log_access(&c, NULL, now);
                linger = true;
                goto done;
            }

            long n = flith_stream_recv(&c.io, buf + have, HTTP_MAX_HEADER_BYTES - have);
            if (n > 0) {
                if (have == 0) first_byte = flith_now_ms();
                have += (size_t)n;
                continue;
            }
            if (n < 0 && flith_last_error_is_timeout()) {
                if (have == 0 && server_stopping()) goto done;
                continue;
            }
            goto done;   /* connexion fermée par le client ou erreur réseau */
        }

        /* ---- 2. Analyse ---- */
        HttpRequest req;
        req.body = NULL;
        req.body_len = 0;
        c.req = NULL;
        c.status = 0;
        c.bytes_sent = 0;
        c.headers_sent = false;
        c.keep_alive = false;
        c.force_close = false;
        uint64_t t0 = flith_now_ms();
        size_t consumed = (size_t)hdr_end + 4;

        int perr = http_parse_request(buf, (size_t)hdr_end, &req);
        if (perr) {
            flith_log(LOG_DEBUG, "Requête invalide depuis %s (%d)", c.ip, perr);
            resp_error(&c, perr, NULL);
            log_access(&c, NULL, t0);
            linger = true;
            goto done;
        }
        c.req = &req;

        /* ---- 3. Corps de la requête ---- */
        if (req.chunked) {
            resp_error(&c, 411, "Chunked request bodies are not supported, please send a Content-Length.");
            log_access(&c, &req, t0);
            linger = true;
            goto done;
        }
        if (req.content_length > g_config.max_body_size) {
            resp_error(&c, 413, NULL);
            log_access(&c, &req, t0);
            linger = true;
            goto done;
        }
        if (req.content_length > 0) {
            size_t cl = (size_t)req.content_length;
            req.body = (char *)malloc(cl + 1);
            if (!req.body) {
                resp_error(&c, 503, NULL);
                log_access(&c, &req, t0);
                goto done;
            }
            size_t avail = have - consumed;
            size_t take = avail < cl ? avail : cl;
            memcpy(req.body, buf + consumed, take);
            consumed += take;

            if (take < cl) {
                const char *expect = http_header_get(&req, "Expect");
                if (expect && req.version_minor == 1 && strcasecmp(expect, "100-continue") == 0)
                    flith_stream_send_all(&c.io, "HTTP/1.1 100 Continue\r\n\r\n", 25);
                size_t got = take;
                uint64_t body_start = flith_now_ms();
                uint64_t last_activity = body_start;
                uint64_t stop_seen = 0;
                while (got < cl) {
                    long n = flith_stream_recv(&c.io, req.body + got, cl - got);
                    bool timed_out = n < 0 && flith_last_error_is_timeout();
                    uint64_t now = flith_now_ms();
                    if (n > 0) {
                        got += (size_t)n;
                        last_activity = now;
                        if (got == cl) break;
                    }
                    if (n > 0 || timed_out) {
                        if (server_stopping() && !stop_seen) stop_seen = now;
                        bool stop_now = stop_seen && (timed_out || now - stop_seen >= STOP_BODY_MS);
                        if (!stop_now && !body_too_slow(now, body_start, last_activity, got)) continue;
                        resp_error(&c, 408, NULL);
                        log_access(&c, &req, t0);
                        linger = true;
                    }
                    free(req.body);
                    goto done;
                }
            }
            req.body[cl] = '\0';
            req.body_len = cl;
        }

        /* ---- 4. Traitement ---- */
        router_handle(&c, &req);
        if (!c.headers_sent) resp_error(&c, 500, NULL);
        log_access(&c, &req, t0);
        free(req.body);
        req.body = NULL;
        c.requests_served++;

        if (c.detached) {             /* WebSocket : la socket vit désormais dans son propre thread */
            free(buf);
            metrics_conn_close();
            return;
        }
        if (!c.keep_alive) {
            linger = c.status >= 400;
            goto done;
        }

        /* ---- 5. Requêtes suivantes déjà reçues (pipelining) ---- */
        memmove(buf, buf + consumed, have - consumed);
        have -= consumed;
    }

done:
    free(buf);
    flith_stream_close(&c.io, linger);
    metrics_conn_close();
}

/* ---------------------------------------------------------------------- */
/* Pool de threads                                                         */
/* ---------------------------------------------------------------------- */

static void *worker_main(void *arg) {
    int index = (int)(intptr_t)arg;
    for (;;) {
        pthread_mutex_lock(&P.mu);
        while (!P.head && !P.shutdown && index < P.limit) pthread_cond_wait(&P.cond, &P.mu);
        if (!P.head) {
            pthread_mutex_unlock(&P.mu);
            break;
        }
        Job *job = P.head;
        P.head = job->next;
        if (!P.head) P.tail = NULL;
        atomic_fetch_sub(&g_queue_size, 1);
        bool stopping = P.shutdown;
        pthread_mutex_unlock(&P.mu);

        if (stopping) flith_socket_close(job->sock);
        else handle_connection(job->sock, job->ip, job->tls);
        free(job);
    }
    return NULL;
}

static bool pool_push(socket_t sock, const char *ip, bool tls) {
    Job *job = (Job *)malloc(sizeof(Job));
    if (!job) return false;
    job->sock = sock;
    snprintf(job->ip, sizeof(job->ip), "%s", ip);
    job->tls = tls;
    job->next = NULL;
    pthread_mutex_lock(&P.mu);
    if (P.tail) P.tail->next = job;
    else P.head = job;
    P.tail = job;
    atomic_fetch_add(&g_queue_size, 1);
    pthread_cond_signal(&P.cond);
    pthread_mutex_unlock(&P.mu);
    return true;
}

static int pool_start(int n) {
    memset(&P, 0, sizeof(P));
    pthread_mutex_init(&P.mu, NULL);
    pthread_cond_init(&P.cond, NULL);
    P.threads = (pthread_t *)calloc((size_t)n, sizeof(pthread_t));
    if (!P.threads) return -1;
    P.limit = n;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, WORKER_STACK_SIZE);
    for (int i = 0; i < n; i++) {
        if (pthread_create(&P.threads[i], &attr, worker_main, (void *)(intptr_t)i) != 0) break;
        P.nthreads++;
    }
    pthread_attr_destroy(&attr);
    if (P.nthreads > 1 && P.nthreads < n) {
        /* Limite du système atteinte (pids_limit d'un conteneur, ulimit -u...). En rendre quelques-uns :
         * il en faut pour surveiller les backends et pour lancer "flith health". */
        int started = P.nthreads;
        int keep = started > 2 * THREAD_RESERVE ? started - THREAD_RESERVE : (started + 1) / 2;
        pthread_mutex_lock(&P.mu);
        P.limit = keep;
        pthread_cond_broadcast(&P.cond);
        pthread_mutex_unlock(&P.mu);
        for (int i = keep; i < started; i++) pthread_join(P.threads[i], NULL);
        P.nthreads = keep;
        flith_log(LOG_WARN, "Limite de threads du système atteinte : %d threads au lieu de %d", keep, n);
    }
    return P.nthreads > 0 ? 0 : -1;
}

static void pool_stop(void) {
    pthread_mutex_lock(&P.mu);
    P.shutdown = true;
    pthread_cond_broadcast(&P.cond);
    pthread_mutex_unlock(&P.mu);
    for (int i = 0; i < P.nthreads; i++) pthread_join(P.threads[i], NULL);
    free(P.threads);
    P.threads = NULL;
    pthread_mutex_destroy(&P.mu);
    pthread_cond_destroy(&P.cond);
}

/* ---------------------------------------------------------------------- */
/* Écoute                                                                  */
/* ---------------------------------------------------------------------- */

static socket_t open_listener(int port_num) {
    char port[8];
    snprintf(port, sizeof(port), "%d", port_num);
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_flags = AI_PASSIVE;
    const char *host = g_config.host;
    if (!strcmp(host, "*") || !host[0]) host = "0.0.0.0";

    int gai = getaddrinfo(host, port, &hints, &res);
    if (gai != 0 || !res) {
        flith_log(LOG_ERROR, "Adresse d'écoute invalide : HOST=%s", g_config.host);
        return FLITH_INVALID_SOCKET;
    }

    socket_t s = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (s == FLITH_INVALID_SOCKET) {
        freeaddrinfo(res);
        flith_log(LOG_ERROR, "Impossible de créer la socket d'écoute");
        return FLITH_INVALID_SOCKET;
    }
    int opt = 1;
#ifdef _WIN32
    setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&opt, sizeof(opt));
#else
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
#endif
    if (res->ai_family == AF_INET6) {
        int off = 0;   /* "::" écoute aussi en IPv4 */
        setsockopt(s, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&off, sizeof(off));
    }
    if (bind(s, res->ai_addr, (int)res->ai_addrlen) != 0) {
        flith_log(LOG_ERROR, "Le port %d est déjà utilisé ou inaccessible (HOST=%s). %s",
                 port_num, g_config.host,
                 port_num == g_config.port ? "Essayez un autre port : flith start 8091" : "Choisissez un autre TLS_PORT dans flith.conf");
        flith_socket_close(s);
        freeaddrinfo(res);
        return FLITH_INVALID_SOCKET;
    }
    freeaddrinfo(res);
    if (listen(s, SOMAXCONN) != 0) {
        flith_log(LOG_ERROR, "listen() a échoué sur le port %d", port_num);
        flith_socket_close(s);
        return FLITH_INVALID_SOCKET;
    }
    return s;
}

static void addr_to_ip(const struct sockaddr_storage *ss, char *out, size_t size) {
    if (ss->ss_family == AF_INET6) {
        const struct sockaddr_in6 *a6 = (const struct sockaddr_in6 *)ss;
        inet_ntop(AF_INET6, (void *)&a6->sin6_addr, out, (socklen_t)size);
        if (strncmp(out, "::ffff:", 7) == 0 && strchr(out + 7, '.'))
            memmove(out, out + 7, strlen(out + 7) + 1);   /* IPv4 vue en IPv6 -> forme IPv4 */
    } else {
        const struct sockaddr_in *a4 = (const struct sockaddr_in *)ss;
        inet_ntop(AF_INET, (void *)&a4->sin_addr, out, (socklen_t)size);
    }
}

static int auto_thread_count(void) {
    int n = flith_cpu_count() * 8;
    if (n < AUTO_THREADS_MIN) n = AUTO_THREADS_MIN;
    if (n > AUTO_THREADS_MAX) n = AUTO_THREADS_MAX;
    return n;
}

int server_run(void) {
    if (flith_net_init() != 0) {
        flith_log(LOG_ERROR, "Initialisation de la pile réseau impossible");
        return 1;
    }
    int threads = g_config.threads > 0 ? g_config.threads : auto_thread_count();

    cache_init(g_config.use_cache ? (size_t)g_config.cache_max_size : 0, (size_t)g_config.cache_file_max);
    ratelimit_init(g_config.rate_limit, g_config.rate_burst);

    /* Écoutes : HTTP (PORT) et, si demandé, HTTPS (TLS_PORT). */
    socket_t ls = open_listener(g_config.port);
    socket_t tls_ls = FLITH_INVALID_SOCKET;
    if (ls != FLITH_INVALID_SOCKET && g_config.tls_port > 0) {
        if (tls_server_init(g_config.tls_cert, g_config.tls_key) == 0) tls_ls = open_listener(g_config.tls_port);
        if (tls_ls == FLITH_INVALID_SOCKET) {
            flith_socket_close(ls);
            ls = FLITH_INVALID_SOCKET;
        }
    }
    if (ls == FLITH_INVALID_SOCKET) {
        tls_server_cleanup();
        flith_net_cleanup();
        return 1;
    }
    if (pool_start(threads) != 0) {
        flith_log(LOG_ERROR, "Impossible de créer les threads de travail");
        flith_socket_close(ls);
        if (tls_ls != FLITH_INVALID_SOCKET) flith_socket_close(tls_ls);
        tls_server_cleanup();
        flith_net_cleanup();
        return 1;
    }
    metrics_init(P.nthreads);
    proxy_init();
    if (g_config.live_reload) livereload_start();

    const char *shown = (!strcmp(g_config.host, "0.0.0.0") || !strcmp(g_config.host, "::")) ? "localhost" : g_config.host;
    flith_log(LOG_INFO, "FLith %s prêt : http://%s:%d  (dossier '%s', %d threads, cache %s, gzip %s)",
             FLITH_VERSION, shown, g_config.port, g_config.public_dir, P.nthreads,
             g_config.use_cache ? "on" : "off", g_config.gzip ? "on" : "off");
    if (tls_ls != FLITH_INVALID_SOCKET)
        flith_log(LOG_INFO, "HTTPS actif : https://%s:%d  (certificat '%s'%s%s)", shown, g_config.tls_port, g_config.tls_cert,
                 g_config.tls_redirect ? ", HTTP redirigé vers HTTPS" : "", g_config.hsts ? ", HSTS" : "");
    flith_log(LOG_INFO, "Appuyez sur Ctrl+C pour arrêter.");
    flith_daemon_ready();

    while (!server_stopping()) {
        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(ls, &rfds);
        socket_t maxfd = ls;
        if (tls_ls != FLITH_INVALID_SOCKET) {
            FD_SET(tls_ls, &rfds);
            if (tls_ls > maxfd) maxfd = tls_ls;
        }
        struct timeval tv = { 0, POLL_SLICE_MS * 1000 };
        int r = select((int)maxfd + 1, &rfds, NULL, NULL, &tv);
        if (r <= 0) continue;

        for (int k = 0; k < 2; k++) {
            socket_t l = k == 0 ? ls : tls_ls;
            if (l == FLITH_INVALID_SOCKET || !FD_ISSET(l, &rfds)) continue;
            bool tls = k == 1;

            struct sockaddr_storage ss;
            socklen_t sl = sizeof(ss);
            socket_t cs = accept(l, (struct sockaddr *)&ss, &sl);
            if (cs == FLITH_INVALID_SOCKET) continue;

            char ip[64] = "-";
            addr_to_ip(&ss, ip, sizeof(ip));

            if (atomic_load(&g_queue_size) >= g_config.max_pending) {
                /* En HTTPS, on ne peut rien écrire en clair : on ferme simplement. */
                static const char busy[] = "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nRetry-After: 1\r\nConnection: close\r\n\r\n";
                if (!tls) flith_send_all(cs, busy, sizeof(busy) - 1);
                flith_socket_close(cs);
                flith_log(LOG_WARN, "File d'attente pleine (%d) : connexion de %s refusée", g_config.max_pending, ip);
                continue;
            }
            if (!pool_push(cs, ip, tls)) flith_socket_close(cs);
        }
    }

    flith_log(LOG_INFO, "Arrêt en cours : fin des requêtes en cours...");
    flith_socket_close(ls);
    if (tls_ls != FLITH_INVALID_SOCKET) flith_socket_close(tls_ls);
    pool_stop();
    tls_server_cleanup();
    cache_destroy();
    flith_net_cleanup();
    flith_log(LOG_INFO, "FLith est arrêté. À bientôt !");
    return 0;
}
