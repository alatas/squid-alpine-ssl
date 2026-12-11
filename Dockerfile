FROM alpine:3.25

LABEL maintainer="alatas@gmail.com" \
      org.opencontainers.image.source="https://github.com/alatas/squid-alpine-ssl"

#set enviromental values for certificate CA generation
ENV CN=squid.local \
    O=squid \
    OU=squid \
    C=US

#build-time proxy for the apk package manager (not kept in the image)
ARG all_proxy
ARG http_proxy=$all_proxy
ARG https_proxy=$all_proxy

RUN apk add --no-cache \
    squid \
    openssl \
    ca-certificates

COPY start.sh /usr/local/bin/
COPY conf/squid.conf conf/nobump.txt /etc/squid/

RUN chmod +x /usr/local/bin/start.sh

EXPOSE 3128 4128

# Alpine's squid package ships no squidclient; ask squid for one of its own internal icons.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD wget -q -O /dev/null http://127.0.0.1:3128/squid-internal-static/icons/SN.png || exit 1

ENTRYPOINT ["/usr/local/bin/start.sh"]
