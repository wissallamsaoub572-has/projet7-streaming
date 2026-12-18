FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*
COPY encode.sh /usr/local/bin/encode.sh
RUN sed -i 's/\r$//' /usr/local/bin/encode.sh && chmod +x /usr/local/bin/encode.sh
ENTRYPOINT ["/usr/local/bin/encode.sh"]
