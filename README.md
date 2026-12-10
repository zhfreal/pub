# MyPublicAssets (`zhfreal/pub`)

Public signed APT repository and package builds for Ubuntu **24.04 LTS (`noble`)** and **26.04 LTS (`resolute`)** on `amd64` and `arm64`, backported from [Ubuntu Launchpad `openssh`](https://launchpad.net/ubuntu/+source/openssh/).

## Install OpenSSH on Ubuntu 24.04 (`noble`) or 26.04 (`resolute`)

```bash
curl -fsSL https://zhfreal.github.io/pub/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/zhfreal-pub-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/zhfreal-pub-archive-keyring.gpg] https://zhfreal.github.io/pub/apt $(. /etc/os-release && echo "$VERSION_CODENAME") main" | sudo tee /etc/apt/sources.list.d/zhfreal-pub.list
sudo apt-get update
sudo apt-get install -y openssh-server openssh-client
```

- **GPG Key Fingerprint**: `7413D5883D9779FA632476534F684EF7510D1CC5` (shared with `zhfreal/polardns`)
- **GitHub Releases**: https://github.com/zhfreal/pub/releases
- **Repository Index**: https://zhfreal.github.io/pub/

## Automated Launchpad Tracking

GitHub Actions (`.github/workflows/build-openssh.yml`) runs daily at `03:00 UTC` via `scripts/detect-latest-openssh.sh` to detect newer `Published` OpenSSH source releases on Launchpad. When a new version is found (not yet published for `noble` and `resolute` on `amd64` and `arm64`), it automatically builds, verifies, signs, and publishes both the GitHub Release and the APT repository.

## Local Build & Verification

Requires Docker:

```bash
# Ubuntu 24.04 (noble)
./scripts/build-openssh-deb.sh --image ubuntu:24.04 --dist noble --backport-suffix '~24.04.1' --out-dir ./dist-noble
./scripts/verify-openssh-deb.sh --image ubuntu:24.04 --deb-dir ./dist-noble --expected-version '1:10.6p2-1ubuntu2~24.04.1'

# Ubuntu 26.04 (resolute)
./scripts/build-openssh-deb.sh --image ubuntu:26.04 --dist resolute --backport-suffix '~26.04.1' --out-dir ./dist-resolute
./scripts/verify-openssh-deb.sh --image ubuntu:26.04 --deb-dir ./dist-resolute --expected-version '1:10.6p2-1ubuntu2~26.04.1'
```
