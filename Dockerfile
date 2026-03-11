# Use Alpine as the base
FROM alpine:3.19

# Install dependencies
RUN apk add --no-cache \
    bash \
    curl \
    openssl \
    ca-certificates \
    libc6-compat \
    shadow

# Install kubectl
RUN curl -LO "https://dl.k8s.io/release/v1.32.0/bin/linux/amd64/kubectl" && \
    chmod +x kubectl && \
    mv kubectl /usr/local/bin/

# Copy argocd binary from the official image
COPY --from=quay.io/argoproj/argocd:v3.0.19 /usr/local/bin/argocd /usr/local/bin/argocd

# Force create the argo user
RUN (userdel $(getent passwd 999 | cut -d: -f1) || true) && \
    useradd -u 999 -m argo

USER 999
WORKDIR /tmp

# Final verification check
RUN kubectl version --client && argocd version --client