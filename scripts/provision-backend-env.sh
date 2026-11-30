#!/bin/bash
# provision-backend-env.sh — what the backend's pixi environment needs on a
# Raspberry Pi beyond its lockfile. `pixi install --locked` does not give
# either step: an environment installed again without them answers /health
# and cannot capture.
#
#   --camera-link     system-packages.pth in the environment (the pixi task
#                     setup-camera-link), so that it imports the system's
#                     python3-picamera2 and python3-libcamera.
#   --gphoto2-source  python-gphoto2 built from source against the system
#                     libgphoto2, in place of the lock's wheel.
#
# Run as the appliance user, with pixi on PATH (setup.sh and update.sh run it
# through their run_as_user). The system packages each step needs
# (python3-picamera2, libgphoto2-dev, pkg-config, gcc) are setup.sh's to
# install; this script installs nothing from apt. Exits non-zero when a step
# fails.
#
# Version: 0.3.3

set -e

cd "$(dirname "${BASH_SOURCE[0]}")/../backend"

for arg in "$@"; do
    case "$arg" in
        --camera-link)
            pixi run setup-camera-link ;;
        --gphoto2-source)
            # The PyPI manylinux wheel bundles its own libgphoto2/libusb
            # stack, whose autodetect finds no cameras on Raspberry Pi OS
            # Bookworm even when the gphoto2 CLI sees them (bench
            # 2026-07-24). Needs pip in the pixi environment. Pinned so
            # golden-card builds are reproducible; keep in lockstep with
            # backend/requirements.txt (gphoto2>=2.6.3,<3). --no-deps because
            # the binding has no Python dependencies; --no-binary only for the
            # binding. The source comes from PyPI or pip's cache.
            if ! pixi run python -m pip --version >/dev/null 2>&1; then
                echo "✗ No pip in the backend's pixi environment: python-gphoto2 cannot be built." >&2
                exit 1
            fi
            pixi run python -m pip install \
                --no-deps --no-binary gphoto2 --force-reinstall "gphoto2==2.6.4" ;;
        *)
            echo "Usage: provision-backend-env.sh [--camera-link] [--gphoto2-source]" >&2
            exit 2 ;;
    esac
done
