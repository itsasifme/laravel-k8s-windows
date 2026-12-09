#!/bin/sh
set -e

# Settings come from Kubernetes env vars, which only exist at runtime.
# So we cache config, routes and views here, not during the image build.
php artisan optimize

exec php-fpm
