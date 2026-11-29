#!/usr/bin/env bash
# One-time setup on the EC2 instance (Ubuntu 24.04): Java 17, Maven, AWS CLI v2, Hadoop 3.5.0.
# Run as the normal 'ubuntu' user from the cloned repository:
#       bash scripts/aws/ec2_setup.sh
# Safe to run again; finished steps are skipped.
set -euo pipefail

HADOOP_VERSION="${HADOOP_VERSION:-3.5.0}"
APPS="$HOME/apps"
DATA="$HOME/hadoopdata"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARCH="$(uname -m)"                      # x86_64 or aarch64
case "$ARCH" in
  x86_64)  JVM_ARCH=amd64;  TARBALL="hadoop-${HADOOP_VERSION}.tar.gz" ;;
  aarch64) JVM_ARCH=arm64;  TARBALL="hadoop-${HADOOP_VERSION}-aarch64.tar.gz" ;;
  *) echo "Unsupported CPU architecture: $ARCH" >&2; exit 1 ;;
esac
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

log "1/5 Installing packages (Java 17, Maven, git, unzip, python3)..."
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  openjdk-17-jdk-headless maven git unzip curl python3 procps

# Ubuntu's 'maven' package can pull in a newer Java; keep Java 17 (Hadoop 3.5.0's target) as the default.
sudo update-alternatives --set java "/usr/lib/jvm/java-17-openjdk-${JVM_ARCH}/bin/java" || true
sudo update-alternatives --set javac "/usr/lib/jvm/java-17-openjdk-${JVM_ARCH}/bin/javac" || true

if ! command -v aws >/dev/null 2>&1; then
  log "2/5 Installing AWS CLI v2..."
  tmp="$(mktemp -d)"
  curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-${ARCH}.zip" -o "$tmp/awscliv2.zip"
  unzip -q "$tmp/awscliv2.zip" -d "$tmp"
  sudo "$tmp/aws/install"
  rm -rf "$tmp"
else
  log "2/5 AWS CLI already installed: $(aws --version 2>&1)"
fi

mkdir -p "$APPS" "$HOME/downloads"
if [[ ! -x "$APPS/hadoop-${HADOOP_VERSION}/bin/hadoop" ]]; then
  log "3/5 Downloading Hadoop ${HADOOP_VERSION} (about 1 GB)..."
  cd "$HOME/downloads"
  ok=0
  for base in \
      "https://dlcdn.apache.org/hadoop/common/hadoop-${HADOOP_VERSION}" \
      "https://downloads.apache.org/hadoop/common/hadoop-${HADOOP_VERSION}" \
      "https://archive.apache.org/dist/hadoop/common/hadoop-${HADOOP_VERSION}"; do
    if curl -fL --retry 3 -o "$TARBALL" "$base/$TARBALL"; then ok=1; break; fi
  done
  (( ok )) || { echo "Could not download $TARBALL from any Apache mirror." >&2; exit 1; }

  log "    Verifying SHA-512 checksum..."
  expected=""
  for base in \
      "https://downloads.apache.org/hadoop/common/hadoop-${HADOOP_VERSION}" \
      "https://archive.apache.org/dist/hadoop/common/hadoop-${HADOOP_VERSION}" \
      "https://dlcdn.apache.org/hadoop/common/hadoop-${HADOOP_VERSION}"; do
    if curl -fsL -o "$TARBALL.sha512" "$base/$TARBALL.sha512"; then
      expected="$(grep -oiE '[a-f0-9]{128}' "$TARBALL.sha512" | head -1)"
      [[ -n "$expected" ]] && break
    fi
  done
  [[ -n "$expected" ]] || { echo "Could not fetch the checksum file; refusing to continue unverified." >&2; exit 1; }
  echo "$expected  $TARBALL" | sha512sum -c -
  tar -xzf "$TARBALL" -C "$APPS"
else
  log "3/5 Hadoop ${HADOOP_VERSION} already unpacked."
fi
ln -sfn "$APPS/hadoop-${HADOOP_VERSION}" "$HOME/hadoop"

log "4/5 Configuring Hadoop for this machine..."
cat > "$HOME/.hadoop_env" <<ENV
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-${JVM_ARCH}
export HADOOP_HOME=\$HOME/hadoop
export HADOOP_CONF_DIR=\$HADOOP_HOME/etc/hadoop
export PATH=\$PATH:\$HADOOP_HOME/bin:\$HADOOP_HOME/sbin
ENV
grep -q 'hadoop_env' "$HOME/.bashrc" || echo 'source "$HOME/.hadoop_env"' >> "$HOME/.bashrc"
# shellcheck disable=SC1091
source "$HOME/.hadoop_env"

bash "$HERE/gen_hadoop_config.sh" "$HADOOP_CONF_DIR" "$DATA"
if ! grep -q 'WEBLOG-SETTINGS' "$HADOOP_CONF_DIR/hadoop-env.sh"; then
  cat >> "$HADOOP_CONF_DIR/hadoop-env.sh" <<ENV

# WEBLOG-SETTINGS (added by ec2_setup.sh)
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-${JVM_ARCH}
export HADOOP_HEAPSIZE_MAX=512m
ENV
fi

log "5/5 Formatting HDFS (first time only)..."
if [[ ! -d "$DATA/dfs/name/current" ]]; then
  hdfs namenode -format -force -nonInteractive
else
  log "    NameNode already formatted - skipping."
fi

echo
hadoop version | head -1
java -version 2>&1 | head -1
mvn -version | head -1
aws --version
echo
log "Setup complete. Next:"
echo "  source ~/.bashrc"
echo "  export RAW_BUCKET=<your raw bucket>  PROCESSED_BUCKET=<your processed bucket>"
echo "  bash scripts/aws/ec2_run_pipeline.sh"
