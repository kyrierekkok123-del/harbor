FROM alpine:3.20
RUN apk add --no-cache ca-certificates curl
COPY rootfs/ /
RUN gunzip -f /usr/local/bin/core.gz /usr/local/bin/edge.gz /usr/local/bin/refresh.gz \
 && chmod +x /usr/local/bin/start.sh /usr/local/bin/core /usr/local/bin/edge /usr/local/bin/refresh
EXPOSE 8080
CMD ["/bin/sh", "/usr/local/bin/start.sh"]
