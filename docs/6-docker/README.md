# Docker Host Setup

Installing Docker on a host. Service catalog and
startup order: [index.md](index.md).

### Docker Installation
1. Set up Docker's apt repository
```sh
# Add Docker's official GPG key:
sudo apt-get update
sudo apt-get install ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# Add the repository to Apt sources:
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
```
2. Install the Docker packages
```sh
sudo apt-get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```
3. Verify successful install
```sh
sudo systemctl status docker
```


### Paths in compose files

Each service uses its real path directly in `compose.yaml` (e.g. `/home/hughboi/data/<service>/...`,
or `./config` relative to the compose file). The old `${CODE_ROOT}`/`${DATA_ROOT}` convention is
retired: [_sunset/Global-File-Paths.md](_sunset/Global-File-Paths.md).
