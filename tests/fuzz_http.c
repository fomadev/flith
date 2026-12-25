/* Copyright (c) 2026 Fordima Inc. All rights reserved.
 * Licensed under the Fordima Public License (FPL) v1.0.
 * See the LICENSE file in the project root for full license information.
 */

/*
 * fuzz_http.c — Fuzzing de l'analyseur HTTP (libFuzzer, voir "make fuzz").
 *
 * L'entrée est un bloc d'en-têtes brut. Les sanitizers détectent les erreurs mémoire ; les
 * REQUIRE vérifient ce que le reste du serveur tient pour acquis sur une requête acceptée.
 */

#include "http.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define REQUIRE(cond) do { \
        if (!(cond)) { fprintf(stderr, "Invariant violé, ligne %d : %s\n", __LINE__, #cond); abort(); } \
    } while (0)

static void check_path(const HttpRequest *r) {
    REQUIRE(memchr(r->path, '\0', sizeof(r->path)) != NULL);
    REQUIRE(r->path[0] == '/' || strcmp(r->path, "*") == 0);

    /* Normaliser deux fois ne change rien : AUTH, PROXY et le disque voient le même chemin. */
    char again[HTTP_MAX_PATH];
    strcpy(again, r->path);
    http_normalize_path(again);
    REQUIRE(strcmp(again, r->path) == 0);

    if (http_path_is_safe(r->path)) {
        REQUIRE(!strchr(r->path, '\\'));
        REQUIRE(!strstr(r->path, "/../"));
        size_t n = strlen(r->path);
        REQUIRE(n < 3 || strcmp(r->path + n - 3, "/..") != 0);
    }
    http_path_has_hidden_segment(r->path);
    http_mime_type(r->path);

    /* Un nom de fichier encodé dans un lien puis décodé redonne le même nom. */
    char url[HTTP_MAX_PATH * 3 + 1], back[HTTP_MAX_PATH];
    http_url_encode_path(r->path, url, sizeof(url));
    REQUIRE(http_url_decode(url, strlen(url), back, sizeof(back)) == (int)strlen(r->path));
    REQUIRE(strcmp(back, r->path) == 0);
}

static void check_value(const char *value) {
    http_header_has_token(value, "close");
    http_parse_date(value);

    char small[16];
    http_html_escape(value, small, sizeof(small));
    REQUIRE(!strpbrk(small, "<>\"'"));

    static const int64_t sizes[] = { 0, 1, 1000, INT64_MAX };
    for (size_t k = 0; k < sizeof(sizes) / sizeof(sizes[0]); k++) {
        int64_t a = -1, z = -1;
        if (http_parse_range(value, sizes[k], &a, &z) == 1) REQUIRE(a >= 0 && a <= z && z < sizes[k]);
    }
}

static void check_headers(const HttpRequest *r) {
    REQUIRE(r->header_count >= 0 && r->header_count <= HTTP_MAX_HEADERS);
    for (int i = 0; i < r->header_count; i++) {
        const char *name = r->headers[i].name, *value = r->headers[i].value;
        REQUIRE(name[0] != '\0' && !strpbrk(name, " \t\r\n:"));
        REQUIRE(!strpbrk(value, "\r\n"));      /* recopié tel quel vers les backends */
        check_value(value);
    }
    http_accepts_gzip(r);

    /* Longueur du corps : jamais ambiguë, sinon une seconde requête pourrait s'y cacher. */
    REQUIRE(r->content_length >= -1);
    REQUIRE(!(r->chunked && r->content_length >= 0));
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    if (size > HTTP_MAX_HEADER_BYTES) return 0;
    char *buf = (char *)malloc(size + 1);      /* taille exacte : ASan voit le moindre dépassement */
    HttpRequest *r = (HttpRequest *)calloc(1, sizeof(*r));
    if (!buf || !r) abort();
    if (size) memcpy(buf, data, size);

    /* L'entrée sert aussi de valeur d'en-tête : le fuzzer atteint ces fonctions bien plus vite
     * qu'en construisant d'abord une requête complète. */
    buf[size] = '\0';
    check_value(buf);

    int rc = http_parse_request(buf, size, r);
    REQUIRE(rc == 0 || rc == 400 || rc == 414 || rc == 431 || rc == 501 || rc == 505);
    if (rc == 0) {
        REQUIRE(r->method[0] != '\0' && r->target && r->query);
        REQUIRE(r->version_minor == 0 || r->version_minor == 1);
        check_path(r);
        check_headers(r);
    }
    free(r);
    free(buf);
    return 0;
}
