#!/bin/bash
# The old and new names of what a unit carries, for the scripts that
# move a unit from one set to the other (the update) and back (the
# rollback). Sourced, never run. Written by tools/rename-dtk/apply.py
# from tools/rename-dtk/map.tsv: change the map, not this file.
#
# CAPTUA_NAMES holds one "<kind>|<old>|<new>" entry per name.
#   captua_name_old <new>   prints the old name of <new>, or fails
#   captua_name_new <old>   prints the new name of <old>, or fails
CAPTUA_NAMES=(
    'path|/boot/firmware/dtk-no-kiosk|/boot/firmware/captua-no-kiosk'
    'path|/etc/dtk|/etc/captua'
    'path|/home/pi/dtk|/home/pi/captua'
    'path|/run/dtk-update-page|/run/captua-update-page'
    'path|/run/dtk-update-page.lock|/run/captua-update-page.lock'
    'path|/run/dtk-update-page.wanted|/run/captua-update-page.wanted'
    'path|/run/dtk-update.lock|/run/captua-update.lock'
    'path|/var/lib/dtk|/var/lib/captua'
    'path|/var/log/dtk|/var/log/captua'
    'unit|/etc/systemd/system/dtk-mdns-alias.service|/etc/systemd/system/captua-mdns-alias.service'
    'unit|/etc/systemd/system/dtk-secrets.service|/etc/systemd/system/captua-secrets.service'
    'unit|/etc/systemd/system/dtk-update-page.service|/etc/systemd/system/captua-update-page.service'
    'unit|/etc/systemd/system/dtk.service|/etc/systemd/system/captua.service'
    'unit|/etc/systemd/system/dtk.service.d|/etc/systemd/system/captua.service.d'
    'unit|dtk-mdns-alias.service|captua-mdns-alias.service'
    'unit|dtk-secrets.service|captua-secrets.service'
    'unit|dtk-update-page.service|captua-update-page.service'
    'unit|dtk.service|captua.service'
    'installed-file|/etc/NetworkManager/dispatcher.d/90-dtk-mdns-alias|/etc/NetworkManager/dispatcher.d/90-captua-mdns-alias'
    'installed-file|/etc/chromium-browser/policies/managed/dtk-no-password-manager.json|/etc/chromium-browser/policies/managed/captua-no-password-manager.json'
    'installed-file|/etc/chromium-browser/policies/managed/dtk-no-translate.json|/etc/chromium-browser/policies/managed/captua-no-translate.json'
    'installed-file|/etc/chromium/policies/managed/dtk-no-password-manager.json|/etc/chromium/policies/managed/captua-no-password-manager.json'
    'installed-file|/etc/chromium/policies/managed/dtk-no-translate.json|/etc/chromium/policies/managed/captua-no-translate.json'
    'installed-file|/etc/sudoers.d/dtk-storage|/etc/sudoers.d/captua-system-helper'
    'installed-file|/etc/sudoers.d/dtk-system-helper|/etc/sudoers.d/captua-system-helper'
    'installed-file|/etc/systemd/journald.conf.d/dtk.conf|/etc/systemd/journald.conf.d/captua.conf'
    'installed-file|/etc/triggerhappy/triggers.d/dtk-vt-escape.conf|/etc/triggerhappy/triggers.d/captua-vt-escape.conf'
    'installed-file|/etc/udev/rules.d/61-dtk-triggerhappy.rules|/etc/udev/rules.d/61-captua-triggerhappy.rules'
    'installed-file|/usr/local/bin/dtk-system-helper|/usr/local/bin/captua-system-helper'
    'installed-file|/usr/local/sbin/dtk-mdns-alias|/usr/local/sbin/captua-mdns-alias'
    'installed-file|/usr/local/sbin/dtk-thd-enqueue|/usr/local/sbin/captua-thd-enqueue'
    'installed-file|/usr/local/sbin/dtk-thd-sync|/usr/local/sbin/captua-thd-sync'
    'installed-file|/usr/local/share/dtk-update-page|/usr/local/share/captua-update-page'
    'installed-file|61-dtk-triggerhappy|61-captua-triggerhappy'
    'installed-file|90-dtk-mdns-alias|90-captua-mdns-alias'
    'installed-file|dtk-mdns-alias|captua-mdns-alias'
    'installed-file|dtk-no-kiosk|captua-no-kiosk'
    'installed-file|dtk-no-password-manager|captua-no-password-manager'
    'installed-file|dtk-no-translate|captua-no-translate'
    'installed-file|dtk-secrets|captua-secrets'
    'installed-file|dtk-storage|captua-system-helper'
    'installed-file|dtk-system-helper|captua-system-helper'
    'installed-file|dtk-thd-enqueue|captua-thd-enqueue'
    'installed-file|dtk-thd-sync|captua-thd-sync'
    'installed-file|dtk-unresolved|captua-unresolved'
    'installed-file|dtk-update|captua-update'
    'installed-file|dtk-update-page|captua-update-page'
    'installed-file|dtk-vt-escape|captua-vt-escape'
    'env-key|DTK_B2_APP_KEY|CAPTUA_B2_APP_KEY'
    'env-key|DTK_B2_KEY_ID|CAPTUA_B2_KEY_ID'
    'env-key|DTK_B2_READ_APP_KEY|CAPTUA_B2_READ_APP_KEY'
    'env-key|DTK_B2_READ_KEY_ID|CAPTUA_B2_READ_KEY_ID'
    'env-key|DTK_CAMERA_KIND_FILE|CAPTUA_CAMERA_KIND_FILE'
    'env-key|DTK_CMP_KEY_ID|CAPTUA_CMP_KEY_ID'
    'env-key|DTK_DATA_DIR|CAPTUA_DATA_DIR'
    'env-key|DTK_ENQUEUE_TIMEOUT|CAPTUA_ENQUEUE_TIMEOUT'
    'env-key|DTK_EXPORTS_DIR|CAPTUA_EXPORTS_DIR'
    'env-key|DTK_FISQUA_BASE_URL|CAPTUA_FISQUA_BASE_URL'
    'env-key|DTK_FISQUA_ENV|CAPTUA_FISQUA_ENV'
    'env-key|DTK_FISQUA_PAIRING_BASE_URL|CAPTUA_FISQUA_PAIRING_BASE_URL'
    'env-key|DTK_FISQUA_POLL_INTERVAL|CAPTUA_FISQUA_POLL_INTERVAL'
    'env-key|DTK_FISQUA_RETRY_BASE|CAPTUA_FISQUA_RETRY_BASE'
    'env-key|DTK_FISQUA_RETRY_MAX|CAPTUA_FISQUA_RETRY_MAX'
    'env-key|DTK_FISQUA_ROTATE_DEG|CAPTUA_FISQUA_ROTATE_DEG'
    'env-key|DTK_FISQUA_TIMEOUT|CAPTUA_FISQUA_TIMEOUT'
    'env-key|DTK_FISQUA_TOKEN|CAPTUA_FISQUA_TOKEN'
    'env-key|DTK_HEALTH_MAX_TRIES|CAPTUA_HEALTH_MAX_TRIES'
    'env-key|DTK_HEALTH_SLEEP_SECS|CAPTUA_HEALTH_SLEEP_SECS'
    'env-key|DTK_HOSTNAME|CAPTUA_HOSTNAME'
    'env-key|DTK_INPUT_DIR|CAPTUA_INPUT_DIR'
    'env-key|DTK_LOG_DIR|CAPTUA_LOG_DIR'
    'env-key|DTK_LOG_LEVEL|CAPTUA_LOG_LEVEL'
    'env-key|DTK_MAX_UPLOAD_BYTES|CAPTUA_MAX_UPLOAD_BYTES'
    'env-key|DTK_OFFSITE_BACKUP_DELAY|CAPTUA_OFFSITE_BACKUP_DELAY'
    'env-key|DTK_OFFSITE_BACKUP_INTERVAL|CAPTUA_OFFSITE_BACKUP_INTERVAL'
    'env-key|DTK_OFFSITE_BUCKET|CAPTUA_OFFSITE_BUCKET'
    'env-key|DTK_OFFSITE_BWLIMIT|CAPTUA_OFFSITE_BWLIMIT'
    'env-key|DTK_OFFSITE_DB_PREFIX|CAPTUA_OFFSITE_DB_PREFIX'
    'env-key|DTK_OFFSITE_DUMP_RECIPIENT|CAPTUA_OFFSITE_DUMP_RECIPIENT'
    'env-key|DTK_OFFSITE_HOLD_FILE|CAPTUA_OFFSITE_HOLD_FILE'
    'env-key|DTK_OFFSITE_KEY_FILE|CAPTUA_OFFSITE_KEY_FILE'
    'env-key|DTK_OFFSITE_READ_REMOTE|CAPTUA_OFFSITE_READ_REMOTE'
    'env-key|DTK_OFFSITE_REMOTE|CAPTUA_OFFSITE_REMOTE'
    'env-key|DTK_OFFSITE_TENANT|CAPTUA_OFFSITE_TENANT'
    'env-key|DTK_PG_DUMP_COMMAND|CAPTUA_PG_DUMP_COMMAND'
    'env-key|DTK_PROC|CAPTUA_PROC'
    'env-key|DTK_RCLONE_BIN|CAPTUA_RCLONE_BIN'
    'env-key|DTK_RCLONE_CONFIG|CAPTUA_RCLONE_CONFIG'
    'env-key|DTK_SKIP_SCHEMA_CHECK|CAPTUA_SKIP_SCHEMA_CHECK'
    'env-key|DTK_STORAGE_RESERVE_GB|CAPTUA_STORAGE_RESERVE_GB'
    'env-key|DTK_SYSTEMD_RUN|CAPTUA_SYSTEMD_RUN'
    'env-key|DTK_THD_SOCKET|CAPTUA_THD_SOCKET'
    'env-key|DTK_THD_TIMEOUT|CAPTUA_THD_TIMEOUT'
    'env-key|DTK_TH_CMD|CAPTUA_TH_CMD'
    'env-key|DTK_UPDATE_HEALTH_TIMEOUT|CAPTUA_UPDATE_HEALTH_TIMEOUT'
    'env-key|DTK_WIFI_DEVICE|CAPTUA_WIFI_DEVICE'
    'docker|dtk-frontend|captua-frontend'
    'docker|name: dtk|name: captua'
    'db-role|dtkadmin|captua'
    'cookie|dtk_session|captua_session'
)

captua_name_old() {
    local entry rest
    for entry in "${CAPTUA_NAMES[@]}"; do
        rest="${entry#*|}"
        if [ "${rest#*|}" = "$1" ]; then printf '%s' "${rest%%|*}"; return 0; fi
    done
    return 1
}

captua_name_new() {
    local entry rest
    for entry in "${CAPTUA_NAMES[@]}"; do
        rest="${entry#*|}"
        if [ "${rest%%|*}" = "$1" ]; then printf '%s' "${rest#*|}"; return 0; fi
    done
    return 1
}
