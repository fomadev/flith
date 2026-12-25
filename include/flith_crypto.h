/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * flith_crypto.h — Primitives intégrées, sans dépendance externe :
 * SHA-1 (poignée de main WebSocket), Base64, CRC-32 et compression gzip.
 */

#ifndef FLITH_CRYPTO_H
#define FLITH_CRYPTO_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

void flith_sha1(const void *data, size_t len, unsigned char out[20]);

/* Retourne la longueur écrite (sans le '\0'), ou 0 si dst est trop petit. */
size_t flith_base64_encode(const unsigned char *src, size_t len, char *dst, size_t dst_size);
/* Retourne la longueur décodée, ou -1 si l'entrée est invalide / dst trop petit. */
long   flith_base64_decode(const char *src, unsigned char *dst, size_t dst_size);

uint32_t flith_crc32(uint32_t crc, const void *data, size_t len);

/* Compresse au format gzip (RFC 1952 / deflate RFC 1951). Résultat alloué avec malloc. */
unsigned char *flith_gzip(const unsigned char *in, size_t len, size_t *out_len);

/* Comparaison en temps constant (évite les attaques temporelles sur les mots de passe). */
bool flith_secure_equals(const char *a, const char *b);

#endif /* FLITH_CRYPTO_H */
