FROM alpine:3.24.4 AS assets

WORKDIR /site
COPY index.html styles.css app.js ./
RUN test -s index.html && test -s styles.css && test -s app.js

FROM alpine:3.24.4 AS runtime

RUN apk add --no-cache \
      libcrypto3=3.5.9-r2 \
      libssl3=3.5.9-r2 \
      nginx=1.28.3-r10 \
    && mkdir -p \
      /tmp/client_temp \
      /tmp/proxy_temp \
      /tmp/fastcgi_temp \
      /tmp/uwsgi_temp \
      /tmp/scgi_temp \
      /usr/share/nginx/html \
      /var/log/nginx \
      /var/lib/nginx \
    && chown -R nginx:nginx \
      /tmp/client_temp \
      /tmp/proxy_temp \
      /tmp/fastcgi_temp \
      /tmp/uwsgi_temp \
      /tmp/scgi_temp \
      /usr/share/nginx/html \
      /var/log/nginx \
      /var/lib/nginx

COPY nginx.conf /etc/nginx/nginx.conf
COPY --from=assets /site/ /usr/share/nginx/html/

USER nginx
EXPOSE 8080
CMD ["nginx", "-g", "daemon off;"]

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD ["wget", "-q", "-O", "-", "http://127.0.0.1:8080/health"]
