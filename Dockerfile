# Use Ubuntu as the base image
FROM ubuntu:latest

# Install davfs2
RUN apt-get update && \
    apt-get install -y davfs2 ca-certificates wget && \
    rm -rf /var/lib/apt/lists/*

# Install MinIO
RUN wget https://dl.min.io/server/minio/release/linux-amd64/minio -O /usr/bin/minio && \
    chmod +x /usr/bin/minio

# Install MinIO Client (MC)
RUN wget https://dl.min.io/client/mc/release/linux-amd64/mc -O /usr/bin/mc && \
    chmod +x /usr/bin/mc

# Copy the mount script into the container
COPY mount-webdav.sh /mount-webdav.sh

# Make the script executable
RUN chmod +x /mount-webdav.sh

# Set the script as the default command
CMD ["/mount-webdav.sh"]

