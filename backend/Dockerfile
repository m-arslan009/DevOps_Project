FROM node:24.16.0-alpine3.22 AS deps

WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

FROM node:24.16.0-alpine3.22 AS runtime

ARG GIT_SHA=dev
ARG APP_VERSION=0.0.0

ENV NODE_ENV=production \
    GIT_SHA=${GIT_SHA} \
    APP_VERSION=${APP_VERSION}

# The published Node image lags Alpine's security fixes, and the runtime
# does not need the npm CLI that ships beside node.
RUN apk add --no-cache \
      libcrypto3=3.5.10-r0 \
      libssl3=3.5.10-r0 \
      musl=1.2.5-r13 \
      musl-utils=1.2.5-r13 \
      zlib=1.4-r0 \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

WORKDIR /app
COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src
COPY --chown=node:node certs ./certs

USER node
EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:3000/health').then((r)=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

CMD ["node", "src/server.js"]
