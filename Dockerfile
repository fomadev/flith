# ==============================================================================
#  FLith 2.0.0 - Image Docker minimale
#
#  docker build -t flith .
#  docker run -p 8090:8090 -v "$PWD/public:/srv/public:ro" flith
#
#  Étape 1 : compilation statique sous Alpine (musl)
#  Étape 2 : image "scratch" (vide) contenant uniquement l'exécutable
#            et le site par défaut  ->  quelques centaines de Ko.
# ==============================================================================

# Version et empreinte figées : une même source redonne le même exécutable. Pour mettre à jour,
# remplacer les deux (docker buildx imagetools inspect alpine:X.Y.Z).
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS build
RUN apk add --no-cache build-base
WORKDIR /src
COPY Makefile ./
COPY include ./include
COPY src ./src
COPY tests ./tests
RUN make STATIC=1 && make test STATIC=1 && strip bin/flith

FROM scratch
COPY --from=build /src/bin/flith /flith
COPY public /srv/public
COPY docker/flith.conf /flith.conf
EXPOSE 8090
USER 65534:65534
HEALTHCHECK --interval=30s --timeout=3s --retries=3 CMD ["/flith", "health"]
ENTRYPOINT ["/flith"]
CMD ["start"]
