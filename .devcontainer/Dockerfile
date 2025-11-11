FROM nvidia/cuda:13.0.1-devel-ubuntu22.04

ARG USERNAME=vscode
ARG USER_UID=1000
ARG USER_GID=1000

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    curl ca-certificates sudo git build-essential locales bzip2 tzdata \
  && rm -rf /var/lib/apt/lists/*

# Create non-root vscode user
RUN groupadd --gid $USER_GID $USERNAME || true \
  && useradd -s /bin/bash --uid $USER_UID --gid $USER_GID -m $USERNAME \
  && echo "$USERNAME ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/$USERNAME

RUN sed -i '/^# en_US.UTF-8/s/^# //' /etc/locale.gen && locale-gen

# Copy post-create script (it will run as part of devcontainer postCreateCommand)
COPY .devcontainer/devcontainer-post-create.sh /tmp/devcontainer-post-create.sh
RUN chmod +x /tmp/devcontainer-post-create.sh

USER vscode
ENV HOME=/home/vscode
WORKDIR /workspace

CMD ["sleep", "infinity"]