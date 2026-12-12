<div align="center">

# laravel-k8s-local

Run a Laravel app on a real Kubernetes cluster on your laptop. Windows, macOS or Linux. One command.

[![CI](https://github.com/itsasifme/laravel-k8s-local/actions/workflows/ci.yml/badge.svg)](https://github.com/itsasifme/laravel-k8s-local/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
![Platforms](https://img.shields.io/badge/runs%20on-Windows%20%7C%20macOS%20%7C%20Linux-555)
![Laravel](https://img.shields.io/badge/Laravel-13-FF2D20?logo=laravel&logoColor=white)
![PHP](https://img.shields.io/badge/PHP-8.4-777BB4?logo=php&logoColor=white)
![kind](https://img.shields.io/badge/kind-Kubernetes-326CE5?logo=kubernetes&logoColor=white)

</div>

---

I wanted to run a Laravel app on real Kubernetes on my laptop, not just Docker Compose. This repo is the setup I ended up with. It runs nginx and php-fpm in one pod (sidecar pattern), a queue worker, and MySQL in a local [kind](https://kind.sigs.k8s.io/) cluster.

Edit code in your editor, refresh the browser, and the change is there. Like a Docker Compose bind mount, but on Kubernetes. You can also switch to image mode, where the code is built into the image like in production.

The same scripts work on Windows, macOS and Linux. Windows with Git Bash needs a few extra fixes (paths get changed, line endings break scripts, `kubectl exec` says "not a TTY"). They are built into the scripts and listed in [Notes per OS](#notes-per-os).

## Contents

- [What you get](#what-you-get)
- [Repo layout](#repo-layout)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Use your own Laravel project](#use-your-own-laravel-project)
- [Live mode and image mode](#live-mode-and-image-mode)
- [Daily commands](#daily-commands)
- [How it works](#how-it-works)
- [Without the scripts](#without-the-scripts)
- [Notes per OS](#notes-per-os)
- [Troubleshooting](#troubleshooting)
- [Clean up](#clean-up)
- [Not for production](#not-for-production)
- [License](#license)

## What you get

```mermaid
flowchart LR
    B(["Browser<br/>localhost:8080"]) -->|NodePort 30080| N

    subgraph K["kind cluster (runs in Docker Desktop)"]
        subgraph P["app pod"]
            N["nginx<br/>static files"] -->|127.0.0.1:9000| F["php<br/>php-fpm"]
        end
        F --> M[("mysql-0<br/>+ volume")]
        W["worker pod<br/>queue worker"] --> M
    end

    S[/"src/ on your machine"/] -.->|live mode| P
    S -.->|live mode| W
```

| Workload | Containers | What it does |
|---|---|---|
| `app` (Deployment) | `nginx`, `php` | nginx serves `public/` and sends PHP requests to php-fpm in the same pod. Migrations run in an init container first. |
| `worker` (Deployment) | `worker` | Runs queued jobs. Same image as `php`, scales on its own. |
| `mysql` (StatefulSet) | `mysql` | MySQL 8.4 with its own volume. |

Both images (`laravel-app:local` and `laravel-nginx:local`) come from one [Dockerfile](docker/Dockerfile).

## Repo layout

```
.
├── src/                    # your Laravel app goes here (empty in git)
├── docker/
│   ├── Dockerfile          # builds both images: app (php-fpm) and nginx
│   ├── php/                # php.ini, php-fpm pool config, start script
│   └── nginx/              # nginx site config
├── k8s/
│   ├── base/               # everything both modes share
│   │   ├── app.env             # Laravel settings (becomes a ConfigMap)
│   │   ├── secrets.env.example # APP_KEY and passwords (becomes a Secret)
│   │   ├── app.yaml            # app pod: nginx + php-fpm, migrations, NodePort service
│   │   ├── worker.yaml         # queue worker
│   │   └── mysql.yaml          # MySQL StatefulSet + headless service
│   └── overlays/
│       ├── live/               # mounts src/ into the pods (default)
│       │   ├── app-patch.yaml      # src/ mounts for the app pod
│       │   ├── worker-patch.yaml   # src/ mounts, queue:listen
│       │   └── vendor-patch.yaml   # copies vendor/ from the image
│       └── image/              # code comes from the images
├── kind/
│   └── cluster.yaml        # kind cluster template: shares src/, maps localhost:8080
├── scripts/
│   ├── setup.sh            # first-time setup, safe to run again
│   ├── redeploy.sh         # rebuild images and restart pods
│   ├── composer.sh         # run Composer without PHP on your machine
│   ├── artisan.sh          # run artisan in the app pod
│   ├── shell.sh            # open a shell in a container
│   └── teardown.sh         # delete the cluster
└── .github/workflows/      # CI: lint, check scripts on macOS, test both modes on Ubuntu
```

## Prerequisites

| Tool | Why | Tested with |
|---|---|---|
| Docker | Builds images, runs the kind cluster | 29.6 |
| [kind](https://kind.sigs.k8s.io/) | Kubernetes inside Docker | 0.31 |
| [kubectl](https://kubernetes.io/docs/reference/kubectl/) | Talks to the cluster | 1.36 |
| bash | Runs the scripts. Git Bash on Windows | 3.2 or newer |
| [k9s](https://k9scli.io/) *(optional)* | A terminal UI for the cluster | 0.51 |

You don't need PHP, Composer or Node on your machine. Everything runs in containers.

**Tested:** the full setup, in both modes, runs on Windows 11 and on Ubuntu (in CI, on every push). On macOS, CI checks the scripts but can't run the full setup, because GitHub's macOS machines have no Docker.

<details>
<summary><strong>Windows</strong></summary>

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and [Git for Windows](https://git-scm.com/download/win) (it gives you Git Bash).
2. Install the rest with [Chocolatey](https://chocolatey.org/) in an **admin** PowerShell:

   ```powershell
   choco install kind kubernetes-cli k9s
   ```

   Or with winget:

   ```powershell
   winget install Kubernetes.kind Kubernetes.kubectl Derailed.k9s
   ```

</details>

<details>
<summary><strong>macOS</strong></summary>

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/). [OrbStack](https://orbstack.dev/) or [Colima](https://github.com/abiosoft/colima) work too.
2. Install the rest with [Homebrew](https://brew.sh/):

   ```bash
   brew install kind kubectl k9s
   ```

Apple Silicon (M1 and newer) works. All images used here have arm64 versions.

</details>

<details>
<summary><strong>Ubuntu / Debian</strong></summary>

1. Install Docker Engine ([official guide](https://docs.docker.com/engine/install/ubuntu/)), then let your user run it without `sudo`:

   ```bash
   curl -fsSL https://get.docker.com | sh
   sudo usermod -aG docker $USER   # log out and back in after this
   ```

2. Install kind and kubectl:

   ```bash
   # kind (use kind-linux-arm64 on ARM machines)
   curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.31.0/kind-linux-amd64
   chmod +x ./kind && sudo mv ./kind /usr/local/bin/kind

   # kubectl
   sudo snap install kubectl --classic
   ```

3. *(Optional)* k9s:

   ```bash
   curl -LO https://github.com/derailed/k9s/releases/latest/download/k9s_linux_amd64.deb
   sudo apt install ./k9s_linux_amd64.deb
   ```

</details>

> [!TIP]
> Give Docker at least 4 GB of memory (Docker Desktop: Settings → Resources). MySQL alone needs about 500 MB.

## Quick start

Open a terminal (**Git Bash** on Windows), then:

```bash
git clone https://github.com/itsasifme/laravel-k8s-local.git
cd laravel-k8s-local
./scripts/setup.sh
```

Open **http://localhost:8080**. Now open `src/routes/web.php` in your editor, change something, save, and refresh the browser.

The first run takes about 5 to 10 minutes. It creates a fresh Laravel app in `src/`, builds the images, creates the cluster and pulls MySQL. Later runs are much faster.

## Use your own Laravel project

Put your project in `src/` so that `src/artisan` exists, then run `./scripts/setup.sh`. The script only creates a new app when `src/` is empty.

Then check these:

- **Settings:** add what your app needs to [k8s/base/app.env](k8s/base/app.env), for example `MAIL_*` or `REDIS_*`. These win over your `src/.env`.
- **Secrets:** put real secrets in `k8s/base/secrets.env`, not in `app.env`. To keep your current `APP_KEY`, paste it there.
- **PHP extensions:** add them to the `install-php-extensions` line in the [Dockerfile](docker/Dockerfile).
- **PHP version:** `PHP_VERSION=8.3 ./scripts/setup.sh`

`src/` is in `.gitignore`, so your app code never gets pushed with this repo. To keep both in one repo, copy `docker/`, `k8s/`, `kind/` and `scripts/` into your project and move your app into `src/`.

## Live mode and image mode

| | Live mode (default) | Image mode |
|---|---|---|
| Start it | `./scripts/setup.sh` | `./scripts/setup.sh --image` |
| Your code | `src/` is mounted into the pods | copied into the images |
| See a change | save the file, refresh | `./scripts/redeploy.sh` |
| New migration | `./scripts/artisan.sh migrate` | runs by itself on redeploy |
| New package | `./scripts/composer.sh require ...`, then `./scripts/redeploy.sh` | same |
| Change `config/` or `src/.env` | shows up right away | `./scripts/redeploy.sh` |
| Queue worker | `queue:listen`, sees your changes | `queue:work`, faster |
| Good for | writing code | testing it like production |

The mode is saved in `.mode`. `redeploy.sh` and later `setup.sh` runs use it, until you pick the other one.

In live mode, run `redeploy.sh` only after `composer require` or `update`, or when you change something in `docker/` or `k8s/`.

**CSS and JS:** run `npm run build` (or `npm run dev`) in `src/` on your machine. That's the one thing that needs Node installed.

## Daily commands

| I want to... | Run |
|---|---|
| Run artisan | `./scripts/artisan.sh migrate:status` |
| Run Composer | `./scripts/composer.sh require laravel/sanctum` |
| Open tinker | `./scripts/artisan.sh tinker` |
| Open a shell | `./scripts/shell.sh` (or `nginx`, `worker`, `mysql`) |
| See pods | `kubectl get pods` |
| Follow Laravel logs | `kubectl logs -f deploy/app -c php` |
| Follow nginx logs | `kubectl logs -f deploy/app -c nginx` |
| See migration output | `kubectl logs deploy/app -c migrate` |
| Follow worker logs | `kubectl logs -f deploy/worker` |
| Open the MySQL shell | `kubectl exec -it mysql-0 -- sh -c 'mysql -u root -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE"'` |
| Connect a DB tool (TablePlus, DBeaver) | `kubectl port-forward svc/mysql 3307:3306`, then use `127.0.0.1:3307` |
| Change a setting in `app.env` | Edit `k8s/base/app.env`, then `kubectl apply -k k8s/overlays/$(cat .mode)` |
| Preview the YAML before applying | `kubectl kustomize k8s/overlays/live` |
| See why something is stuck | `kubectl get events --sort-by=.lastTimestamp` |
| Watch everything in a UI | `k9s` |

`setup.sh` points `kubectl` at this cluster and the `laravel` namespace, so plain `kubectl` commands work without `-n laravel`.

<details>
<summary><strong>k9s keys worth knowing</strong></summary>

Type `:` and a resource name to switch views: `:pods`, `:deploy`, `:sts`, `:svc`, `:secrets`.

| Key | Does |
|---|---|
| `l` | Logs |
| `s` | Shell into the container |
| `d` | Describe |
| `y` | Show YAML |
| `Shift-F` | Port-forward |
| `/` | Filter the list |
| `Esc` | Back |

</details>

## How it works

**nginx and php-fpm share one pod.** They are two containers in the `app` pod, so they start, scale and stop together. nginx sends PHP requests to `127.0.0.1:9000`, and php-fpm only listens on localhost, so nothing outside the pod can reach it. The pod is ready only when nginx can reach php-fpm: the readiness probe calls `/fpm-ping`, which nginx forwards to php-fpm's ping page. The liveness probe calls `/healthz`, which only checks nginx, so a slow PHP request never makes Kubernetes restart nginx.

**Redeploys don't drop requests.** The new pod starts and gets ready before the old one stops. Both containers have a 5-second `preStop` sleep, so the old pod keeps answering while Kubernetes moves traffic away from it.

**How live mode gets your code into the pods.** kind shares your `src/` folder with the cluster node at `/app-src` ([kind/cluster.yaml](kind/cluster.yaml)). The live overlay mounts it at `/var/www` in the php, nginx and worker containers. It also turns on two settings: opcache checks files for changes (at most every 2 seconds), and Laravel doesn't cache config or routes at start. Without them, you'd keep seeing old code.

**Except `vendor/`.** Reading a file through the mount is about 250 times slower than from the pod's own disk on Windows, and `vendor/` has thousands of files. With it mounted, a page took 2 to 5 seconds. So in live mode the image is built with Composer dev packages, and an init container copies its `vendor/` to a local volume at pod start. Pages now take about 0.3 seconds. That's why a new package needs `redeploy.sh`. Your `src/vendor` is still there for your editor's autocomplete.

**Image mode keeps code inside the images.** It works the same way in production, and requests are faster because nothing is read from your disk. `php artisan optimize` runs when the container starts, and the worker uses `queue:work`.

**Config comes from env vars.** `k8s/base/app.env` becomes a ConfigMap and `k8s/base/secrets.env` becomes a Secret. Kustomize adds a hash to their names, so when you change one, the pods restart by themselves. Env vars win over values in `src/.env`.

**Migrations run before the app starts.** The `app` pod has init containers that run in order: one waits for MySQL, the next runs `php artisan migrate --force`. Live mode adds one more at the start, `copy-vendor`. So `redeploy.sh` also runs your new migrations. The worker waits until there are no pending migrations, because it needs the `jobs` table. This is also why `app` has 1 replica: two pods would run migrations at the same time.

**Nothing runs as root** except MySQL's start script, which needs it to set up the data folder. php-fpm runs as `www-data`, nginx uses the [unprivileged image](https://hub.docker.com/r/nginxinc/nginx-unprivileged) on port 8080, all Linux capabilities are dropped, and pods don't get a Kubernetes API token.

**No port-forward for the app.** [kind/cluster.yaml](kind/cluster.yaml) maps `localhost:8080` to NodePort `30080`, which is the `app` service. `kubectl port-forward` stops when you close the terminal or the pod restarts. This doesn't.

**Images are loaded, not pulled.** kind can't see images on your machine, so `kind load docker-image` copies them into the cluster. The manifests use the tag `local` with `imagePullPolicy: IfNotPresent`. With `:latest`, Kubernetes would try to pull from Docker Hub and fail.

## Without the scripts

The scripts only run normal commands. If you want to learn what's going on, or do it by hand:

```bash
export MSYS_NO_PATHCONV=1   # Windows Git Bash only, see Notes per OS

# 1. Create the cluster. First put the full path to src/ in place of SRC_DIR
#    in kind/cluster.yaml (setup.sh saves that copy as kind/cluster.local.yaml).
kind create cluster --name laravel-local --config kind/cluster.local.yaml

# 2. Build both images. For live mode, add --build-arg COMPOSER_DEV=true to both.
docker build -f docker/Dockerfile --target app   -t laravel-app:local .
docker build -f docker/Dockerfile --target nginx -t laravel-nginx:local .

# 3. Copy them into the cluster
kind load docker-image laravel-app:local laravel-nginx:local --name laravel-local

# 4. Deploy. Needs k8s/base/secrets.env: copy secrets.env.example and fill it in.
#    Live mode on Linux: chmod -R a+rwX src/storage src/bootstrap/cache first.
kubectl apply -k k8s/overlays/live      # or k8s/overlays/image
kubectl get pods -n laravel -w

# Image mode, after a code change: steps 2 and 3, then
kubectl rollout restart deployment/app deployment/worker -n laravel
```

## Notes per OS

The scripts already handle everything below. It's here so you know what's going on, and for when you type commands by hand.

### Windows

**Git Bash changes paths.** `kubectl exec deploy/app -- ls /var/www` turns into `ls C:/Program Files/Git/var/www`. Put `MSYS_NO_PATHCONV=1` in front of the command, or add `export MSYS_NO_PATHCONV=1` to your `~/.bashrc`.

**Line endings break shell scripts.** If Git saves `start.sh` with Windows line endings, the container fails with `/bin/sh^M: not found`. [.gitattributes](.gitattributes) forces Linux line endings, and the Dockerfile removes stray ones too.

**"The input device is not a TTY".** The old Git Bash window (mintty) can't run `kubectl exec -it` directly. Use `winpty kubectl exec -it ...`, or use Git Bash inside Windows Terminal or VS Code. `artisan.sh` and `shell.sh` add `winpty` when needed.

**Docker volume paths.** `docker run -v $(pwd):/app` gives Docker a path like `/e/my/folder`, which it doesn't understand. In Git Bash, use `$(pwd -W)`. It gives `E:/my/folder`.

**Live mode is a bit slower.** Docker Desktop reads files from `C:\` or `E:\` slowly. `vendor/` already comes from the image (see [How it works](#how-it-works)), so pages take about 0.3 seconds instead of 0.25 in image mode. For the best speed, put the repo inside WSL2 (for example `\\wsl$\Ubuntu\home\you\laravel-k8s-local`) and run the scripts from a WSL terminal.

### macOS

**Old bash is fine.** macOS still ships bash 3.2 from 2007. The scripts are written for it, and CI runs them on macOS on every push.

**Apple Silicon.** Docker builds arm64 images by default, and kind runs an arm64 node. Nothing to change.

### Linux

**"permission denied" from Docker.** Your user isn't in the `docker` group. Run `sudo usermod -aG docker $USER`, then log out and back in. Don't run the scripts with `sudo`.

**File owner.** On Linux, `setup.sh` and `composer.sh` create files in `src/` as your user, not as root, so you can edit them. In live mode, php runs as user 82, so `setup.sh` lets everyone write to `src/storage` and `src/bootstrap/cache`. That's normal for local Laravel work.

### All systems

**Port 8080 is already used.** Change `hostPort` in [kind/cluster.yaml](kind/cluster.yaml) and `APP_URL` in `k8s/base/app.env`, then run `./scripts/teardown.sh` and `./scripts/setup.sh`. Port mappings only apply when the cluster is created.

## Troubleshooting

**`ErrImagePull` or `ImagePullBackOff`.** The image isn't in the cluster. Run `./scripts/redeploy.sh`. If you renamed an image, change it in both `k8s/` and `scripts/_common.sh`.

**App pod stuck at `Init:...`.** It's waiting for MySQL, or a migration failed. In live mode, `copy-vendor` runs first. Check each step:

```bash
kubectl logs deploy/app -c copy-vendor      # live mode only
kubectl logs deploy/app -c wait-for-mysql
kubectl logs deploy/app -c migrate
```

**App pod shows `1/2` Ready.** nginx can't reach php-fpm. Check `kubectl logs deploy/app -c php`. In image mode, a broken config or route cache often shows up here, because `php artisan optimize` runs at start.

**`Access denied for user 'laravel'` after editing `secrets.env`.** MySQL only reads the password on its first start. After that, it's stored on the volume. Put the old password back, or delete the data with `./scripts/teardown.sh` and run `./scripts/setup.sh`.

**My change doesn't show up.** Check the mode with `cat .mode`. In image mode, run `./scripts/redeploy.sh`. In live mode, wait 2 seconds and refresh: opcache checks files at most that often. Changes to `docker/` or new packages need `./scripts/redeploy.sh`. A value in `src/.env` is ignored when `k8s/base/app.env` sets the same key.

**"This cluster can't see src/".** The cluster was created before live mode existed, or from another folder. Run `./scripts/teardown.sh`, then `./scripts/setup.sh`.

**App pod stuck at `ContainerCreating` in live mode.** Same cause as above: the node has no `/app-src`. Check with `kubectl describe pod -l app.kubernetes.io/name=app`.

**Something else.** `kubectl describe pod -l app.kubernetes.io/name=app` usually tells you why.

## Clean up

```bash
./scripts/teardown.sh
```

This deletes the cluster and the database. Your code in `src/` and `k8s/base/secrets.env` stay. Run `./scripts/setup.sh` to start again.

## Not for production

This is for local development and for learning Kubernetes. For a real cluster you would also want:

- Images pushed to a registry with a real tag (the git SHA), not loaded with kind
- Secrets from a secret manager (Sealed Secrets, External Secrets), not a file
- A managed database (RDS, Cloud SQL), not MySQL in a pod
- Migrations in a Job, so the app can run more than 1 replica
- An Ingress or Gateway with TLS, plus an HPA for scaling

## License

[MIT](LICENSE)
