# Captua

![Version](https://img.shields.io/badge/version-0.4.0-orange)

**Captua** is the software of the **Digitization Toolkit**, an integrated toolkit of hardware, software, and documentation that allows lower-resourced institutions, collectives, and communities to digitize their archival collections at low cost.

The project builds on a decade of community-based digitization work in the Global South. The DIY book-scanning equipment that made that work possible — cheap digital cameras and single-board computers — has become increasingly obsolete or unavailable; the Digitization Toolkit replaces it with sustainable, up-to-date technologies. Captua runs a Raspberry Pi–based capture station driving paired cameras (ArduCam modules or gPhoto2-compatible DSLRs) through a web interface, in Spanish and English, for image capture, metadata entry, and export — designed to work entirely offline. An alpha version will be tested at the Santa Barbara Mission Archive-Library (SBMAL).

## Tech Stack

- **Hardware**: Raspberry Pi CM4 + CM4IO, Raspberry Pi 5 (dual camera embedded), 2 × 64MP ArduCam autofocus cameras, 2 × Canon EOS Rebel T7 (or other gPhoto2-compatible DSLRs)
- **Backend**: Python, FastAPI
- **Frontend**: Svelte
- **Database**: PostgreSQL

## Status

> Captua is in active development. Current release: [0.4.0](https://github.com/UCSB-AMPLab/captua/releases/tag/0.4.0), which lets an administrator enter the offsite settings and set the time zone from Settings, and refuses a capture with a lens on AF or before the capture screen's questions are answered. [0.3.3](https://github.com/UCSB-AMPLab/captua/releases/tag/0.3.3) gave a unit's service, folders and settings the name captua in place of the placeholder dtk. With [0.3.2](https://github.com/UCSB-AMPLab/captua/releases/tag/0.3.2), an update runs the new version's own steps on its first run. [0.3.1](https://github.com/UCSB-AMPLab/captua/releases/tag/0.3.1) moved Captua's code into a single repository. [0.3.0](https://github.com/UCSB-AMPLab/captua/releases/tag/0.3.0) lets an administrator choose what a unit sends outside, pair a unit with Fisqua from Settings, and work from Fisqua's queue. [0.1.0-beta](https://github.com/UCSB-AMPLab/captua/releases/tag/0.1.0-beta) was the first release built to be tested in day-to-day operation in an archive. It is tested on one configuration: a Captua unit with two Canon EOS Rebel T7 cameras connected over gphoto2, and a monitor, keyboard and mouse.

## Release History

See the [GitHub Releases page](https://github.com/UCSB-AMPLab/captua/releases) for version history and release notes.

***

## Quick Start

### Development (any machine, no cameras)

```bash
# One-command startup (all services in Docker)
./scripts/start-dev.sh
```

Or manually:
```bash
docker compose -f docker-compose.yml -f docker-compose.dev.yml --profile with-backend up
```

### Production (Raspberry Pi with cameras)

```bash
# Build the frontend image first (requires internet — do this at home/office):
docker compose build

# Then take it offline and run:
./scripts/start.sh
```

Or manually:
```bash
# Start database and frontend behind Nginx (base compose + Pi overlay)
docker compose -f docker-compose.yml -f docker-compose.pi.yml up -d --pull never

# Start backend natively with pixi (production mode, no --reload)
cd backend && pixi run start
```

The Pi overlay (`docker-compose.pi.yml`) is required in production: it bind-mounts Postgres at `/var/lib/captua/db/postgres` (instead of the base compose's `postgres_data` named volume) and adds the Nginx reverse proxy that puts frontend and backend behind one origin on port 80.

**Access (production):** [http://localhost](http://localhost) (Nginx, port 80 — proxies `/` to the frontend and `/api/` to the backend) | [http://localhost:8000/docs](http://localhost:8000/docs) (API, direct)
**Access (dev):** [http://localhost:5173](http://localhost:5173) (frontend, Vite) | [http://localhost:8000/docs](http://localhost:8000/docs) (API)

**Note:** The native backend is required for camera access due to Raspberry Pi-specific libraries (libcamera, picamera2).

### Backend Dependency Management

The backend uses **pixi** for dependency management:

```bash
# First time setup
cd backend
pixi install --locked
pixi run setup-camera-link  # Raspberry Pi only

# Start backend
pixi run dev
```

**rclone is a runtime dependency of the backend**, not a developer convenience, and it does not come from pixi or from apt. The offsite backup path shells out to it to push captures and compressed `pg_dumpall` dumps to Backblaze B2, and to verify each upload against the SHA1 in a bucket listing (NEH-249, NEH-227). The minimum version is **1.70**: Debian Bookworm packages rclone 1.60, which fails B2 authentication for application keys created after mid-2024, and fails in a way indistinguishable from a wrong key, so a unit running it reports every backup as a credentials problem. `scripts/provision-rclone.sh` therefore installs a pinned official static build under `/usr/local/bin`, verifying its SHA-256 against a checksum recorded in that script before installing anything; it runs from `scripts/setup.sh` at provisioning, and asserts the version of the build it staged before promoting it, refusing to finish on one that is too old. It uses the network in two cases only: to fetch the pinned build when the rclone already present is missing or below the floor, and to check a newly written credential against its bucket. A unit that already has a good rclone and is not being given a new credential makes no network call at all. The same script records the unit's tenant prefix (`--tenant`; replacing a recorded one also needs `--change-tenant`) and the age public key its catalogue dumps are encrypted to (`--dump-recipient`), each checked against the rule the backend applies to it, and, when the key file also carries `READ_KEY_ID` and `READ_APP_KEY`, writes a second, read-only remote beside the upload remote for restoring freed files; it refuses an age private key, and the same key id for both remotes.

## Production Distribution (SD Card Imaging)

The toolkit is designed to ship as a pre-flashed SD card. The end user only needs to insert the card, power on the Pi, and the application starts automatically — no internet connection required.

### Building the golden SD card (requires internet, done once)

Flash Raspberry Pi OS Lite (64-bit) on Debian 13 "Trixie", the plain "Raspberry Pi
OS Lite (64-bit)" entry in Raspberry Pi Imager, or **Raspberry Pi OS (Legacy,
64-bit) Lite — Debian 12 "Bookworm"**. A unit with Canon cameras works the same on
both. A unit with Pi cameras has the preview, the focus and zoom controls and RAW
capture only on Bookworm: on Trixie the backend cannot load picamera2 and drives
the cameras through `rpicam-still`, which captures JPEG with autofocus.
In Imager's advanced options set the username to **`pi`** — the service and kiosk
installers hardcode `User=pi` and `/home/pi/captua` — and enable SSH if provisioning
headless.

```bash
# 0. Prerequisites — none of these ship with a fresh Raspberry Pi OS Lite
sudo apt update && sudo apt install -y git
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER          # re-login for this to take effect
# pixi is pinned: older versions cannot read the committed pixi.lock format
# (keep in lockstep with PIXI_VERSION in scripts/setup.sh)
curl -fsSL https://pixi.sh/install.sh | PIXI_VERSION=v0.73.0 bash

# 1. Clone the repository. The submodules are registered over SSH; this makes
#    git fetch them over HTTPS, so the clone needs no GitHub key
git config --global url."https://github.com/".insteadOf "git@github.com:"
git clone --recurse-submodules https://github.com/UCSB-AMPLab/captua.git ~/captua
cd ~/captua

# 2. Run the one-time provisioning script (internet required here)
#    Creates .env if missing, builds Docker images, installs pixi env,
#    applies DB migrations
sudo ./scripts/setup.sh

# 3. Install and enable the systemd service (auto-start on boot)
sudo ./scripts/install-service.sh
sudo systemctl start captua

# 4. Kiosk mode (fullscreen browser on the attached display)
sudo ./scripts/installkb.sh
sudo ./scripts/install-kiosk-service.sh

# 5. Verify the app is running
curl http://localhost:8000/health   # → {"status":"ok"}
curl -I http://localhost            # → HTTP 200 (the interface, through nginx)
```

From another machine on the network, the unit answers at `http://captua.local`.

> **Do the first run camera-less.** Complete steps 0–5 and pass the health
> checks above with no cameras attached, then connect the cameras (see the
> camera guides at [captua.org/docs/cameras](https://captua.org/docs/cameras/)) and re-verify. When something fails,
> this isolates the fault to the camera layer instead of the whole build.

### Creating an SD card image

```bash
# On the Pi — shut down cleanly
sudo systemctl stop captua
sudo poweroff

# On a host machine with the SD card inserted (replace sdX with your device)
sudo dd if=/dev/sdX of=captua-$(date +%Y%m%d).img bs=4M status=progress
# Compress for storage/transfer
xz -T0 captua-$(date +%Y%m%d).img
```

### Flashing for end users

Use [Raspberry Pi Imager](https://www.raspberrypi.com/software/) (or `dd`) to write the `.img` to a new SD card.  
The application starts automatically on boot — no configuration needed.

### What's self-contained after provisioning

| Component | Stored at | Requires internet after setup? |
|---|---|---|
| Frontend (SvelteKit) | Docker image in `/var/lib/docker/` | No |
| PostgreSQL | Docker image in `/var/lib/docker/` | No |
| Backend Python env | `backend/.pixi/` | No |
| camera libraries | `/usr/lib/python3/dist-packages/` | No (system OS) |
| Application data | `/var/lib/captua/` | No |

## Setup

This repository uses **Git submodules** for the `frontend` and `backend` code.  
When cloning, make sure to fetch submodules as well:

```bash
# Clone with submodules
git clone --recurse-submodules git@github.com:UCSB-AMPLab/captua.git
```

If you already cloned without `--recurse-submodules`, you can initialize and update submodules manually:

```bash
git submodule update --init --recursive
```

To bring the submodules to the exact versions this repo pins (after pulling the superproject):

```bash
git pull
git submodule update --init --recursive
```

Do not use `--remote` here: it moves the submodules to their branch tips instead of the tested commits the superproject records. `--remote` belongs only to the deliberate pointer bump — see the [Git workflow](https://captua.org/docs/developers/git-workflow/) guide.

***

## Development Documentation

The guides for operators, deployment and development, and the API reference, are at [captua.org/docs](https://captua.org/docs/) (in Spanish at [captua.org/guia](https://captua.org/guia/)).

## Credits and Acknowledgments

Captua is developed by Adelaida Ávila, Juan Cobo Betancourt (grant PI), Jairo Melo Flórez, Santiago Muñoz Arbeláez (grant co-PI), Lucrezia Pograri, and Catalina Salguero at the Archives, Memory, and Preservation Lab of the University of California, Santa Barbara and at the University of Texas at Austin.

Captua has been made possible in part by a major grant from the National Endowment for the Humanities: Democracy demands wisdom. ([NEH Award HAA-304052-25](https://awardsearch.neh.gov/AwardDetail.aspx?gn=HAA-304052-25): "Digitization Toolkit: a Blueprint for Egalitarian Access to Technology in Low-Resource Environments".)

Any views, findings, conclusions, or recommendations expressed in this software do not necessarily represent those of the National Endowment for the Humanities.

<img src="assets/neh-preferred-seal.jpg" alt="National Endowment for the Humanities" width="250">

## License

Copyright © 2025 UCSB – Archives, Memory & Preservation Lab.

This program is free software: you can redistribute it and/or modify it under
the terms of the GNU Affero General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option) any
later version. See [LICENSE](LICENSE) for the full text.

Hardware CAD files and documentation are released under CC BY 4.0.
