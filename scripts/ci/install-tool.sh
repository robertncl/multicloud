#!/bin/bash
# Install pinned command-line tools, refusing any download whose SHA-256
# differs from the value reviewed here.
# Usage: install-tool.sh <trivy|cosign|actionlint|kubelogin|oc>...
set -euo pipefail

bin="${TOOL_BIN:-$HOME/.local/bin}"
mkdir -p "$bin"

install_one() {
  local tool="$1" url sha tmp
  case "$tool" in
    trivy)
      url=https://github.com/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-64bit.tar.gz
      sha=c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6 ;;
    cosign)
      url=https://github.com/sigstore/cosign/releases/download/v3.1.7/cosign-linux-amd64
      sha=51c91de4d1a42872db0067b48518175e8cb08f6c1d53c21bdc8cb1c552f53afe ;;
    actionlint)
      url=https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz
      sha=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8 ;;
    kubelogin)
      url=https://github.com/Azure/kubelogin/releases/download/v0.2.23/kubelogin-linux-amd64.zip
      sha=d4c6f4f6aef1bbbc187c4ce818946e8b2f0624cdf58b80f7e0beaceeb51c6c9e ;;
    oc)
      url=https://mirror.openshift.com/pub/openshift-v4/clients/ocp/5.0.6/openshift-client-linux-5.0.6.tar.gz
      sha=8dbbf30d026c1cb2d927d1c01b28df1d1e331570701158856ca75a7782edd1f1 ;;
    *) echo "unknown tool: $tool" >&2; return 1 ;;
  esac

  tmp="$(mktemp -d)"
  curl --fail --silent --show-error --location --proto '=https' --retry 3 -o "$tmp/download" "$url"
  echo "$sha  $tmp/download" | sha256sum --check --quiet
  case "$url" in
    *.tar.gz) tar -xzf "$tmp/download" -C "$tmp" "$tool" ;;
    *.zip) unzip -q -j "$tmp/download" "*/$tool" -d "$tmp" ;;
    *) mv "$tmp/download" "$tmp/$tool" ;;
  esac
  install -m 0755 "$tmp/$tool" "$bin/$tool"
  rm -rf "$tmp"
  echo "installed $tool"
}

for tool in "$@"; do install_one "$tool"; done
if [[ -n "${GITHUB_PATH:-}" ]]; then echo "$bin" >> "$GITHUB_PATH"; fi
