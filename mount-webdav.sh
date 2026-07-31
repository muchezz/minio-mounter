#!/bin/bash
# Exit on any error
set -e

# Check for necessary environment variables and exit if not set
: "${WEBDAV_URL:?Environment variable WEBDAV_URL not set}"
: "${MOUNT_POINT:?Environment variable MOUNT_POINT not set}"
: "${SECRETS_PATH:?Environment variable SECRETS_PATH not set}"
: "${MINIO_CONSOLE_PORT:?Environment variable MINIO_CONSOLE_PORT not set}"

# Create a symlink to /proc/self/mounts to avoid mount.davfs error
if [ ! -e /etc/mtab ]; then
  ln -sf /proc/self/mounts /etc/mtab
  echo "Created symlink for /etc/mtab"
fi

# Copy secrets file to the correct location
if [ -f "${SECRETS_PATH}" ]; then
  cp "${SECRETS_PATH}" /etc/davfs2/secrets
  echo "Secrets file copied to /etc/davfs2/secrets"
else
  echo "Secrets file not found at ${SECRETS_PATH}"
  exit 1
fi

# Change the permissions of the secrets file
chmod 0600 /etc/davfs2/secrets
echo "Permissions set for the secrets file"

# Apply davfs2 tuning for large uploads
# Default cache_size (50MB) is insufficient for large multipart uploads (74GB+)
# causing IncompleteBody errors. 4GB cache prevents mid-stream flush interruptions.
cat >> /etc/davfs2/davfs2.conf << EOF

# Tuned for large uploads
cache_size      4096
buf_size        64
delay_upload    0
use_locks       0
EOF
echo "davfs2 config tuned for large uploads"

# Mount WebDAV with retry
mount_webdav() {
  if mountpoint -q "${MOUNT_POINT}"; then
    umount -l "${MOUNT_POINT}" 2>/dev/null || true
  fi
  echo "Mounting WebDAV..."
  mount -t davfs "${WEBDAV_URL}" "${MOUNT_POINT}"
  echo "Mount successful"
}

mount_with_retry() {
  local attempts=5
  local delay=10
  for i in $(seq 1 $attempts); do
    echo "Mount attempt $i/$attempts"
    if mount_webdav; then
      return 0
    fi
    echo "Mount failed, retrying in ${delay}s..."
    sleep $delay
  done
  echo "Mount failed after $attempts attempts, exiting"
  exit 1
}

# Health check via write test (not just mountpoint check)
check_mount() {
  local testfile="${MOUNT_POINT}/.healthcheck"
  if ! touch "${testfile}" 2>/dev/null; then
    return 1
  fi
  rm -f "${testfile}"
  return 0
}

# Graceful shutdown
cleanup() {
  echo "Shutting down..."
  if [ -n "${MINIO_PID}" ]; then
    kill "${MINIO_PID}" 2>/dev/null
    wait "${MINIO_PID}" 2>/dev/null || true
  fi
  umount -l "${MOUNT_POINT}" 2>/dev/null || true
  echo "Shutdown complete"
}
trap cleanup SIGTERM SIGINT

# Initial mount
mount_with_retry

# Start MinIO in background
echo "Starting MinIO server..."
MINIO_VOLUMES="${MOUNT_POINT}" /usr/bin/minio server \
  --console-address "${MINIO_CONSOLE_PORT}" \
  "${MOUNT_POINT}" &
MINIO_PID=$!
echo "MinIO server started (PID: ${MINIO_PID})"

# Monitor loop — remount if davfs2 goes stale
while true; do
  sleep 30

  # Exit if MinIO died
  if ! kill -0 "${MINIO_PID}" 2>/dev/null; then
    echo "MinIO process died unexpectedly, exiting"
    exit 1
  fi

  # Remount if write test fails
  if ! check_mount; then
    echo "Mount unhealthy detected, attempting remount..."
    mount_with_retry
    echo "Remount successful"
  fi
done