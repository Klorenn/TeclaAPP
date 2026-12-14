# The image scripts/linux.sh runs in: Swift 6.4.3 plus the libudev headers that hidapi's Linux
# backend (Sources/CHidapi) needs. Built once by the script; a change here builds a new one.
FROM swift:6.4.3
RUN apt-get update \
    && apt-get install -y --no-install-recommends libudev-dev \
    && rm -rf /var/lib/apt/lists/*
