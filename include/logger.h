/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * logger.h — Journalisation thread-safe (console colorée ou fichier).
 */

#ifndef FLITH_LOGGER_H
#define FLITH_LOGGER_H

#include <stdbool.h>
#include "platform.h"

typedef enum {
    LOG_DEBUG = 0,
    LOG_INFO  = 1,
    LOG_WARN  = 2,
    LOG_ERROR = 3
} LogLevel;

/* file_path NULL ou vide => sortie standard. Retourne -1 si le fichier ne peut pas être ouvert. */
int  flith_log_init(LogLevel min_level, const char *file_path);
void flith_log_set_level(LogLevel min_level);
void flith_log_close(void);

void flith_log(LogLevel level, const char *format, ...) FLITH_PRINTF(2, 3);

/* Ligne de journal d'accès (une par requête), sans préfixe de niveau. */
void flith_log_access(const char *line);

bool flith_log_level_parse(const char *s, LogLevel *out);
const char *flith_log_level_name(LogLevel level);

#endif /* FLITH_LOGGER_H */
