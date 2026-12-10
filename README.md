# MyPublicAssets (`zhfreal/pub`)

Public signed APT repository and package builds for Ubuntu 26.04 (`resolute`), including **OpenSSH 10.6p2** (`1:10.6p2-1ubuntu2~26.04.1`) backported from [Ubuntu Launchpad `openssh`](https://launchpad.net/ubuntu/+source/openssh/).

## Install OpenSSH 10.6p2 on Ubuntu 26.04 (`amd64` / `arm64`)

```bash
curl -fsSL https://zhfreal.github.io/pub/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/zhfreal-pub-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/zhfreal-pub-archive-keyring.gpg] https://zhfreal.github.io/pub/apt resolute main" | sudo tee /etc/apt/sources.list.d/zhfreal-pub.list
sudo apt-get update
sudo apt-get install -y openssh-server openssh-client
```

- **GPG Key Fingerprint**: `7413D5883D9779FA632476534F684EF7510D1CC5` (shared with `zhfreal/polardns`)
- **GitHub Releases**: https://github.com/zhfreal/pub/releases
- **Repository Index**: https://zhfreal.github.io/pub/

## Local Build & Verification

Requires Docker and `ubuntu:26.04`:

```bash
./scripts/build-openssh-deb.sh --out-dir ./dist
./scripts/verify-openssh-deb.sh --deb-dir ./dist
```
