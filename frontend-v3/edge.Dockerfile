# Edge image: multi-stage. Stage 1 builds the SPA; stage 2 serves dist
# from nginx. The edge config and the SPA runtime config are operator-supplied
# at runtime, so the image carries no topology and no keys.
ARG SPA_ROOT=/usr/share/nginx/html
FROM node:20 AS spa-build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci
ARG VITE_API_BASE_URL=/api
ENV VITE_API_BASE_URL=$VITE_API_BASE_URL
COPY . .
RUN npm run build

FROM nginx:alpine
ARG SPA_ROOT
COPY --from=spa-build /src/dist ${SPA_ROOT}/
COPY edge-config.sh /docker-entrypoint.d/40-config-json.sh
RUN chmod +x /docker-entrypoint.d/40-config-json.sh
