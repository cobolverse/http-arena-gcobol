# pot.cbl -> gcobol 16 (GCC's COBOL front end) -> one binary
# -fno-strict-aliasing: pot.cbl reads text as numbers through REDEFINES, and without it
# gcobol 16 at -O2 reorders those reads and writes, and the pot hangs.
FROM ubuntu:26.04 AS build
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends gcobol-16 gcc libc6-dev \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY pot.cbl .
RUN gcobol-16 -O2 -fno-strict-aliasing -o pot pot.cbl \
 && mkdir -p /out/lib \
 && ldd pot | awk '/=> \// {print $3}' | grep -v -E '/(libc|libm|ld-linux)[.-]' \
    | xargs -r -I{} cp -L {} /out/lib/

FROM ubuntu:26.04
COPY --from=build /out/lib /usr/local/lib/pot
ENV LD_LIBRARY_PATH=/usr/local/lib/pot
COPY --from=build /src/pot /pot
EXPOSE 8080
CMD ["/pot"]
