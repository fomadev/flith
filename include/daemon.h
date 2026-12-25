/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * daemon.h — Mode arrière-plan (Linux/macOS) et fichier PID.
 */

#ifndef FLITH_DAEMON_H
#define FLITH_DAEMON_H

#include <stdbool.h>

/*
 * Détache le processus du terminal (double fork). Le processus de départ attend de savoir si le
 * serveur a vraiment démarré. Retourne 0 dans le démon, 1 dans le processus de départ quand le
 * démon est prêt, -1 en cas d'échec.
 */
int  flith_daemonize(void);

/* Appelé par le serveur une fois les ports ouverts. Sans effet hors du mode démon. */
void flith_daemon_ready(void);

bool flith_pidfile_write(const char *path);
long flith_pidfile_read(const char *path);     /* -1 si absent ou invalide */
void flith_pidfile_remove(const char *path);

/* Envoie SIGTERM au processus du fichier PID et attend son arrêt. Retourne 0 si arrêté. */
int  flith_stop_daemon(const char *pid_path);

#endif /* FLITH_DAEMON_H */
