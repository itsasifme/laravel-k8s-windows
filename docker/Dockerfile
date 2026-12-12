# syntax=docker/dockerfile:1
#
# One Dockerfile, two images. Both run in the same Kubernetes pod.
#   --target app    php-fpm with your Laravel code
#   --target nginx  nginx with your public/ files and built assets
#
# Build from the repo root (scripts/redeploy.sh does this for you):
#   docker build --file docker/Dockerfile --target app --tag laravel-app:local .
# For live mode, add: --build-arg COMPOSER_DEV=true

ARG PHP_VERSION=8.4
ARG NODE_VERSION=24

# -----------------------------------------------------------------------------
# base: PHP, the extensions Laravel needs, and Composer
# -----------------------------------------------------------------------------
FROM php:${PHP_VERSION}-fpm-alpine AS base

# This tool installs PHP extensions and their system packages in one step.
COPY --from=mlocati/php-extension-installer:2 /usr/bin/install-php-extensions /usr/local/bin/
RUN install-php-extensions pdo_mysql bcmath intl opcache pcntl zip

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
ENV COMPOSER_ALLOW_SUPERUSER=1 \
    COMPOSER_CACHE_DIR=/tmp/composer-cache

COPY docker/php/php.ini      ${PHP_INI_DIR}/conf.d/zz-app.ini
COPY docker/php/php-fpm.conf /usr/local/etc/php-fpm.d/zzz-app.conf

WORKDIR /var/www

# -----------------------------------------------------------------------------
# vendor: Composer packages
# -----------------------------------------------------------------------------
FROM base AS vendor

# Live mode builds with dev packages too (scripts/_common.sh sets this),
# because the pods use this vendor/ folder, not the one in src/.
ARG COMPOSER_DEV=false

# Composer files first, so Docker reuses this layer when only PHP code changes.
COPY src/composer.* ./
RUN --mount=type=cache,target=/tmp/composer-cache \
    if [ "${COMPOSER_DEV}" = "true" ]; then no_dev=""; else no_dev="--no-dev"; fi \
    && composer install ${no_dev} --no-scripts --no-autoloader --prefer-dist --no-interaction

COPY src/ ./
RUN if [ "${COMPOSER_DEV}" = "true" ]; then no_dev=""; else no_dev="--no-dev"; fi \
    && composer dump-autoload --optimize ${no_dev} --no-interaction

# -----------------------------------------------------------------------------
# assets: CSS and JS built with Vite (skipped if there is no package.json)
# -----------------------------------------------------------------------------
FROM node:${NODE_VERSION}-alpine AS assets
WORKDIR /var/www

# vendor/ comes along, because some Vite and Tailwind setups read files from it.
COPY --from=vendor /var/www ./
RUN --mount=type=cache,target=/root/.npm \
    if [ -f package.json ]; then \
        if [ -f package-lock.json ]; then npm ci; else npm install; fi \
        && npm run build; \
    fi \
    && mkdir -p public/build

# -----------------------------------------------------------------------------
# app: php-fpm
# -----------------------------------------------------------------------------
FROM base AS app

COPY --from=vendor /var/www ./
COPY --from=assets /var/www/public/build ./public/build

# Laravel only writes to storage/ and bootstrap/cache/.
# The rest of the code stays owned by root, so the app can't change it.
RUN mkdir -p storage/logs \
             storage/framework/cache/data \
             storage/framework/sessions \
             storage/framework/views \
             bootstrap/cache \
    && chown -R www-data:www-data storage bootstrap/cache

COPY docker/php/start.sh /usr/local/bin/start
# Remove Windows line endings, in case Git added them.
RUN sed -i 's/\r$//' /usr/local/bin/start && chmod +x /usr/local/bin/start

# 82 is www-data in Alpine. A number, not a name, so Kubernetes can check
# runAsNonRoot. It matches runAsUser in k8s/base/app.yaml.
USER 82:82
CMD ["start"]

# -----------------------------------------------------------------------------
# nginx: serves static files, sends PHP requests to php-fpm in the same pod
# -----------------------------------------------------------------------------
FROM nginxinc/nginx-unprivileged:stable-alpine AS nginx

COPY docker/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY --from=assets /var/www/public /var/www/public

EXPOSE 8080
