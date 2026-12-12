#!/bin/sh
set -e

if [ "${LARAVEL_OPTIMIZE:-true}" = "true" ]; then
  # Image mode. Settings come from Kubernetes env vars, which only exist
  # at runtime. So we cache config, routes and views here, not in the build.
  php artisan optimize
else
  # Live mode. Remove old caches, in case you ran "artisan optimize" on
  # your machine. Otherwise Laravel would ignore your changes.
  php artisan config:clear
  php artisan route:clear
  php artisan event:clear
fi

exec php-fpm
