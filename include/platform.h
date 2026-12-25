/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * platform.h — Couche d'abstraction système (Windows / Linux / macOS).
 *
 * Tout ce qui diffère d'un OS à l'autre (sockets, fichiers, temps, mémoire)
 * passe par ici. Le reste du code n'utilise jamais directement Winsock ou
 * les appels POSIX spécifiques.
 */

#ifndef FLITH_PLATFORM_H
#define FLITH_PLATFORM_H

#ifdef _WIN32
    #ifndef WIN32_LEAN_AND_MEAN
    #define WIN32_LEAN_AND_MEAN
    #endif
    #include <winsock2.h>
    #include <ws2tcpip.h>
    #include <windows.h>
    typedef SOCKET socket_t;
    #define FLITH_INVALID_SOCKET INVALID_SOCKET
    #define FLITH_PATH_SEP '\\'
#else
    #include <sys/types.h>
    #include <sys/socket.h>
    #include <netinet/in.h>
    #include <netinet/tcp.h>
    #include <arpa/inet.h>
    #include <netdb.h>
    #include <unistd.h>
    typedef int socket_t;
    #define FLITH_INVALID_SOCKET (-1)
    #define FLITH_PATH_SEP '/'
#endif

#include <stdio.h>
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <time.h>

#define FLITH_PATH_MAX 1024

/* Vérification des formats printf par le compilateur (MinGW utilise la variante GNU). */
#if defined(__MINGW32__)
    #define FLITH_PRINTF(fmt, args) __attribute__((format(gnu_printf, fmt, args)))
#elif defined(__GNUC__)
    #define FLITH_PRINTF(fmt, args) __attribute__((format(printf, fmt, args)))
#else
    #define FLITH_PRINTF(fmt, args)
#endif

/* Informations sur un fichier, indépendantes de l'OS (tailles 64 bits). */
typedef struct {
    int64_t size;
    time_t  mtime;
    bool    is_dir;
    bool    is_file;
} flith_stat_t;

/* ---- Réseau ---- */
int   flith_net_init(void);
void  flith_net_cleanup(void);
void  flith_socket_close(socket_t s);
int   flith_socket_set_recv_timeout(socket_t s, int ms);
int   flith_socket_set_send_timeout(socket_t s, int ms);
int   flith_send_all(socket_t s, const void *buf, size_t len);
long  flith_recv(socket_t s, void *buf, size_t len);
bool  flith_last_error_is_timeout(void);
void  flith_set_last_error(bool timeout);   /* pour les couches au-dessus de recv (TLS) */
int   flith_connect_tcp(const char *host, const char *port, int timeout_ms, socket_t *out);
bool  flith_ip_is_loopback(const char *ip);

/* ---- Fichiers (chemins UTF-8, y compris sous Windows) ---- */
int   flith_stat(const char *path, flith_stat_t *st);
/* Écrit dans `out` le nom réel de root+path sur le disque, relatif à root. Sous Windows, un même
 * fichier répond à plusieurs noms (casse, nom court "GIT~1") ; ailleurs, copie `path`. -1 si échec. */
int   flith_real_subpath(const char *root, const char *path, char *out, size_t size);
FILE *flith_fopen(const char *path, const char *mode);
int   flith_fseek64(FILE *f, int64_t offset);
bool  flith_mkdir(const char *path);
bool  flith_path_is_absolute(const char *path);
int   flith_getcwd(char *buf, size_t size);

/* Parcours de répertoire (noms UTF-8). */
typedef struct flith_dir flith_dir_t;
flith_dir_t *flith_dir_open(const char *path);
const char *flith_dir_next(flith_dir_t *d);   /* NULL à la fin ; ignore "." et ".." */
void        flith_dir_close(flith_dir_t *d);

/* ---- Temps ---- */
void     flith_gmtime(time_t t, struct tm *out);
void     flith_localtime(time_t t, struct tm *out);
time_t   flith_timegm(struct tm *tm);
uint64_t flith_now_ms(void);          /* horloge monotone en millisecondes */
void     flith_sleep_ms(int ms);

/* ---- Système ---- */
int      flith_cpu_count(void);
uint64_t flith_rss_bytes(void);       /* mémoire résidente du processus (0 si inconnue) */
long     flith_getpid(void);
bool     flith_stdout_is_tty(void);

#endif /* FLITH_PLATFORM_H */
