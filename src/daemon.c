/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

#include "daemon.h"
#include "logger.h"
#include "platform.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef _WIN32
    #include <unistd.h>
    #include <signal.h>
    #include <fcntl.h>
    #include <errno.h>
    #include <sys/types.h>
    #include <sys/stat.h>
#endif

#ifndef _WIN32
static int g_ready_fd = -1;   /* côté démon du tube qui le relie au processus de départ */

/* Attend l'octet envoyé par flith_daemon_ready(). Tube fermé sans octet : le démon est mort. */
static int wait_ready(int fd) {
    char byte;
    ssize_t n;
    do n = read(fd, &byte, 1); while (n < 0 && errno == EINTR);
    close(fd);
    return n == 1 ? 1 : -1;
}
#endif

void flith_daemon_ready(void) {
#ifndef _WIN32
    if (g_ready_fd < 0) return;
    if (write(g_ready_fd, "1", 1) < 0) { /* le processus de départ a été interrompu : sans importance */ }
    close(g_ready_fd);
    g_ready_fd = -1;
#endif
}

int flith_daemonize(void) {
#ifdef _WIN32
    flith_log(LOG_WARN, "Le mode démon n'existe pas sous Windows : FLith reste au premier plan.");
    return -1;
#else
    fflush(stdout);
    fflush(stderr);

    int ready[2];
    if (pipe(ready) != 0) return -1;

    pid_t pid = fork();                 /* 1. le parent attend le démarrage, puis rend la main */
    if (pid < 0) {
        close(ready[0]);
        close(ready[1]);
        return -1;
    }
    if (pid > 0) {
        close(ready[1]);
        return wait_ready(ready[0]);
    }
    close(ready[0]);
    g_ready_fd = fcntl(ready[1], F_DUPFD, 3);   /* hors de 0-2, redirigés plus bas */
    close(ready[1]);
    if (g_ready_fd < 0) _exit(1);
    fcntl(g_ready_fd, F_SETFD, FD_CLOEXEC);

    if (setsid() < 0) _exit(1);         /* 2. nouvelle session, plus de terminal de contrôle */
    signal(SIGHUP, SIG_IGN);

    pid = fork();                       /* 3. ne pourra jamais réacquérir de terminal */
    if (pid < 0) _exit(1);
    if (pid > 0) _exit(0);

    umask(022);
    if (chdir("/") != 0) _exit(1);      /* 4. ne bloque aucun point de montage */

    int fd = open("/dev/null", O_RDWR); /* 5. entrées/sorties standard vers /dev/null */
    if (fd >= 0) {
        dup2(fd, STDIN_FILENO);
        dup2(fd, STDOUT_FILENO);
        dup2(fd, STDERR_FILENO);
        if (fd > STDERR_FILENO) close(fd);
    }
    return 0;
#endif
}

bool flith_pidfile_write(const char *path) {
    if (!path || !path[0]) return true;
    FILE *f = flith_fopen(path, "w");
    if (!f) return false;
    fprintf(f, "%ld\n", flith_getpid());
    fclose(f);
    return true;
}

long flith_pidfile_read(const char *path) {
    FILE *f = flith_fopen(path, "r");
    if (!f) return -1;
    long pid = -1;
    if (fscanf(f, "%ld", &pid) != 1) pid = -1;
    fclose(f);
    return pid > 0 ? pid : -1;
}

void flith_pidfile_remove(const char *path) {
    if (path && path[0]) remove(path);
}

int flith_stop_daemon(const char *pid_path) {
#ifdef _WIN32
    (void)pid_path;
    fprintf(stderr, "`flith stop` n'est disponible que sous Linux/macOS.\n"
                    "Sous Windows : Ctrl+C dans la fenêtre de FLith, ou `taskkill /IM flith.exe`.\n");
    return 1;
#else
    long pid = flith_pidfile_read(pid_path);
    if (pid <= 0) {
        fprintf(stderr, "Aucun fichier PID valide trouvé (%s). FLith tourne-t-il en mode démon ?\n", pid_path);
        return 1;
    }
    if (kill((pid_t)pid, SIGTERM) != 0) {
        if (errno == ESRCH) {
            fprintf(stderr, "Le processus %ld n'existe plus. Suppression du fichier PID obsolète.\n", pid);
            flith_pidfile_remove(pid_path);
            return 0;
        }
        fprintf(stderr, "Impossible d'arrêter le processus %ld (permissions ?).\n", pid);
        return 1;
    }
    printf("Signal d'arrêt envoyé au processus %ld", pid);
    fflush(stdout);
    for (int i = 0; i < 100; i++) {         /* attend jusqu'à 10 secondes */
        if (kill((pid_t)pid, 0) != 0) {
            printf("\nFLith est arrêté.\n");
            flith_pidfile_remove(pid_path);
            return 0;
        }
        if (i % 10 == 0) { printf("."); fflush(stdout); }
        flith_sleep_ms(100);
    }
    printf("\nLe processus ne s'est pas arrêté dans les temps.\n");
    return 1;
#endif
}
