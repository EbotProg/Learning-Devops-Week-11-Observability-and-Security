############################################################
# Build stage
############################################################
FROM node:jod-alpine AS build
WORKDIR /tmp
COPY package*.json ./
# exact locked versions (incl. dev deps for the build); cache mount = fewer downloads
RUN --mount=type=cache,target=/root/.npm npm ci --no-audit --no-fund
COPY . .
RUN npm run build
# keep only production dependencies
RUN npm prune --omit=dev

############################################################
# Release stage
############################################################
FROM node:jod-alpine AS release
WORKDIR /parse-server
# npm is not needed at runtime and carries vulnerabilities (Trivy) → remove it
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx
COPY --from=build --chown=node:node /tmp/node_modules ./node_modules
COPY --from=build --chown=node:node /tmp/dist ./dist
COPY --from=build --chown=node:node /tmp/package.json ./package.json
VOLUME ["/parse-server/cloud"]
EXPOSE 1337
USER node
# node directly (not npm start): no npm needed, and the app receives SIGTERM itself
CMD ["node", "dist/index.js"]
