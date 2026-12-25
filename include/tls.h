/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * tls.h — E/S d'une connexion cliente, en clair (HTTP) ou chiffrée (HTTPS).
 *
 * Tout le code qui parle à un client passe par FlithStream : quand la
 * connexion est chiffrée, recv/send traversent le module TLS (rustls,
 * compilé avec `make TLS=1`), sinon ils vont directement à la socket.
 * Sans TLS=1, ce fichier n'ajoute aucune dépendance : tls est toujours NULL.
 */

#ifndef FLITH_TLS_H
#define FLITH_TLS_H

#include <stdbool.h>
#include <stddef.h>
#include "platform.h"

typedef struct RtlsSession RtlsSession;

typedef struct {
    socket_t     sock;
    RtlsSession *tls;            /* NULL : connexion en clair */
} FlithStream;

/* Vrai si FLith a été compilé avec la prise en charge de HTTPS (make TLS=1). */
bool tls_compiled(void);
/* Vérifie qu'un certificat et une clé PEM sont utilisables (flith check, démarrage). */
bool tls_check_files(const char *cert, const char *key, char *err, size_t err_size);
/* Charge le contexte serveur partagé. 0 si ok. */
int  tls_server_init(const char *cert, const char *key);
void tls_server_cleanup(void);

/* Démarre le chiffrement sur une connexion acceptée. 0 si ok. */
int  flith_stream_start_tls(FlithStream *s);
/* Comme flith_recv : > 0 octets, 0 = fermée, -1 = erreur (flith_last_error_is_timeout() valable). */
long flith_stream_recv(FlithStream *s, void *buf, size_t len);
/* Comme flith_send_all : 0 si tout est parti. */
int  flith_stream_send_all(FlithStream *s, const void *buf, size_t len);
/* Ferme la connexion (close_notify TLS) ; linger : laisse le client lire la réponse avant le reset. */
void flith_stream_close(FlithStream *s, bool linger);

static inline bool flith_stream_is_tls(const FlithStream *s) { return s->tls != NULL; }

#endif /* FLITH_TLS_H */
