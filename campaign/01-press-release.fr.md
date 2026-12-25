<p align="center"><img src="../branding/flith-logo-light.png" alt="FLith" width="420"></p>

# LITH devient FLith : la version 2.0.0 apporte le HTTPS natif à un serveur web livré dans une image Docker de 115 Ko

**Kinshasa (RDC), le 25 décembre 2026.** FomaDev publie aujourd'hui FLith v2.0.0, un serveur web HTTP/1.1 et reverse proxy léger, écrit en C11 standard. Cette version donne un nouveau nom au projet et ajoute le HTTPS natif grâce à un module Rust optionnel.

## Pourquoi ce nouveau nom

Le projet s'appelait jusqu'ici LITH. Il devient **FLith** : le F désigne Fordima / FomaDev, l'équipe à l'origine du projet, et « Lith » conserve le nom d'origine. Le nouveau logo représente un F taillé dans la pierre, avec une clé de voûte verte.

FLith reste le même projet, avec les mêmes mainteneurs. Le code se trouve désormais sur [github.com/fomadev/flith](https://github.com/fomadev/flith).

## Les nouveautés de la v2.0.0

**HTTPS natif, en option de compilation.** La commande `make TLS=1` ajoute un petit module Rust fondé sur rustls. Il prend en charge TLS 1.2 et 1.3, la reprise de session, la redirection de HTTP vers HTTPS et HSTS. Les fichiers statiques, gzip, les requêtes Range, le reverse proxy et le live reload fonctionnent tous en HTTPS.

**La version par défaut reste en C pur.** Sans `TLS=1`, FLith n'a besoin que de la bibliothèque C du système : ni OpenSSL, ni zlib. Avec cette option, les bibliothèques Rust sont liées statiquement à l'exécutable.

**Un meilleur relais derrière HTTPS.** Les backends reçoivent désormais le bon en-tête `X-Forwarded-Proto` lorsqu'un visiteur arrive en HTTPS.

**Des images Docker officielles.** Les images `linux/amd64` et `linux/arm64` sont construites et testées à chaque version.

## Ce que FLith fait déjà

- **Reverse proxy :** répartition de charge round-robin, basculement automatique et health checks des backends.
- **Fichiers statiques :** cache LRU en mémoire, compression gzip intégrée, `sendfile()` sous Linux et requêtes Range pour la vidéo et la reprise de téléchargement.
- **Mode développement :** `flith start --dev` recharge le navigateur par WebSocket à chaque modification de fichier.
- **Supervision :** métriques Prometheus sur `/__flith/metrics` et état du serveur en JSON sur `/__flith/status`.
- **Protection :** délais de lecture stricts contre les attaques slowloris, limitation de débit par IP, authentification Basic et contrôle des chemins d'accès.

L'image Docker, construite à partir de `scratch`, représente 115 Ko de téléchargement en `linux/amd64` (129 Ko en `linux/arm64`) et occupe environ 360 Ko une fois décompressée en `linux/amd64`. Au repos, le conteneur utilise environ 8,9 Mio de mémoire. L'exécutable standard pèse 148 Ko sous macOS, 337 Ko sous Windows et 1,4 Mo sous Linux, où la bibliothèque C est intégrée. FLith fonctionne sous Windows, Linux et macOS ; l'exécutable macOS précompilé est destiné à Apple Silicon.

## Disponibilité

FLith v2.0.0 est disponible sur [GitHub Releases](https://github.com/fomadev/flith/releases). Les exécutables précompilés et les images Docker utilisent la version standard ; le HTTPS demande pour l'instant de compiler les sources avec `make TLS=1`.

Le code source est public, sous licence Fordima Public License. L'utilisation des exécutables compilés est gratuite, y compris en entreprise. La redistribution commerciale et certains autres usages nécessitent une autorisation ; le fichier LICENSE en donne les termes exacts.

**À propos de FomaDev.** FomaDev développe FLith et fait partie de Fordima. FomaDev est un éditeur et laboratoire logiciel indépendant basé à Kinshasa, dédié à la création d'outils d'infrastructure, de bases de données et de développement légers et performants.

**Contact :** [github.com/fomadev/flith/issues](https://github.com/fomadev/flith/issues)
