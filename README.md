# Ubuntu Homelab Kit

Run a home automation server, a media library and a private photo archive on one Ubuntu machine. Start with the two-service core. Add either storage stack when its disk is ready. A missing photo drive leaves Home Assistant available.

| Project | Containers | Local web ports |
| --- | --- | --- |
| [Core](core.yaml) | Home Assistant, Nginx dashboard | 8123, 8080 |
| [Media](media.yaml) | Jellyfin, Seerr, Sonarr, Radarr, Prowlarr, Bazarr, Transmission | 8096, 5055, 8989, 7878, 9696, 6767, 9092 |
| [Photos](photos.yaml) | Immich server, machine learning, PostgreSQL with VectorChord, Valkey | 2283 |

The [host guide](host/README.md) includes Tailscale SSH, a TigerVNC virtual XFCE desktop, Cockpit's terminal, an authenticated read-only Samba share, UUID mounts and optional zswap. Each host feature is opt-in.

## 1. Prepare Ubuntu

For a new host, download an [Ubuntu Server LTS image](https://ubuntu.com/download/server) or [Ubuntu Desktop image](https://ubuntu.com/download/desktop) compatible with your CPU. [Verify the image](https://ubuntu.com/tutorials/how-to-verify-ubuntu) before writing installation media. Install to the intended OS disk with data disks disconnected, update the system and reconnect storage after first boot. Existing Ubuntu installations can start at the package step. An SSD for Docker and databases helps with simultaneous photo indexing and library scans. Check [Immich requirements](https://docs.immich.app/install/requirements/) before sizing memory. Install Git, Python 3 and the disk utilities.

```bash
sudo apt update
sudo apt install git python3 util-linux curl
```

Install [Docker Engine and the Compose plugin](https://docs.docker.com/engine/install/ubuntu/). Use a trusted login with access to the local rootful Docker socket. Docker group membership grants root-equivalent access. Use a recent Compose v2 with support for `up --wait`. Verify access as the account that will run the kit.

```bash
docker info >/dev/null
docker compose version
```

## 2. Start the core

Copy the repository HTTPS URL from GitHub's **Code** menu.

```bash
read -rp 'Repository HTTPS URL: ' repo
git clone "$repo" ~/ubuntu-homelab-kit
cd ~/ubuntu-homelab-kit
./test.sh
./lab init
./lab validate
./lab up core
./lab check core
```

Open [the dashboard](http://127.0.0.1:8080) and [Home Assistant](http://127.0.0.1:8123) on the server. Finish account creation from a trusted session. The dashboard lists all optional applications. The links require the corresponding service and local port. From another device, use [SSH tunnels over Tailscale](host/README.md#cockpit-and-web-apps). Add forwards for other apps as needed, such as `-L 127.0.0.1:5055:127.0.0.1:5055`.

Home Assistant uses bridge networking. Configure devices by IP when multicast discovery is unavailable. USB adapters, GPUs and radio devices require hardware-specific mappings.

## 3. Add storage

`./lab init` writes a mode-600 .env once. It generates separate random database and Transmission passwords and uses your numeric UID and GID. Keep an encrypted backup of this file. Edit it locally, using [the example](.env.example) as a reference. Keep each setting on one line without quotes or spaces.

1. Follow [storage by UUID](host/README.md#storage-by-uuid) for the stack you want. The example assumes dedicated ext4 filesystems. Identify each volume by UUID and confirm its contents before changing permissions.
2. Set MEDIA_UUID or PHOTO_UUID and the corresponding absolute mount path in .env. Set TZ to your timezone. Keep separate roots for photos and media.
3. Create directories **only on verified mounts**. The following examples use the default paths for a new empty library. Run just the relevant block.

```bash
mountpoint -q /srv/lab/media && sudo install -d -o "$(id -u)" -g "$(id -g)" -m 0750 \
  /srv/lab/media/library/{movies,series} /srv/lab/media/downloads
./lab up media
./lab check media
```

```bash
mountpoint -q /srv/lab/photos && sudo install -d -m 0750 /srv/lab/photos/library
./lab up photos
./lab check photos
```

The launcher checks the actual writable mount, device, UUID and data directories before starting storage projects. It compares the host and container device numbers and inodes after startup. Use the launcher for these stacks. Direct Compose commands bypass these checks.

## 4. Wire up the applications

- In Jellyfin add movie and show libraries at `/library/movies` and `/library/series`. Jellyfin has read-only media access. Seerr connects to `http://jellyfin:8096` inside the media network.
- Connect Sonarr and Radarr to Transmission at `transmission:9091` using account `downloader` and TRANSMISSION_PASSWORD. Use `/downloads` and separate categories for movies and series. Set root folders to the corresponding library directories. Separate bind mounts can require copies during import.
- Configure Prowlarr, Bazarr and Seerr with the application API keys from your own admin pages. Use `http://sonarr:8989` and `http://radarr:7878`. Enable authentication in each app. For slow disks, set **Rescan after refresh** to **Manual** and refresh after out-of-band file changes.
- Register the first Immich administrator locally. Upload a small test photo, verify download and watch the job queues. Start with low concurrency for face detection and smart search. The ML service also handles interactive queries.
- The Immich files follow the [v4.0.1 release](https://github.com/immich-app/immich/releases/tag/v4.0.1) for a fresh install. Use the [upstream migration guide](https://immich.app/blog/v4-migration) before reusing older data. Never start a new PostgreSQL major version on an old data directory.

## 5. Start at boot and retry missing drives

The optional user unit expects the checkout at `~/ubuntu-homelab-kit`. Install it as the same account used for setup. Enable only configured projects.

```bash
install -Dm644 lab@.service ~/.config/systemd/user/lab@.service
systemctl --user daemon-reload
sudo loginctl enable-linger "$USER"
systemctl --user enable --now lab@core
systemctl --user enable --now lab@media lab@photos
journalctl --user -u lab@media -n 30
```

Each failed startup retries after 60 seconds. The storage stacks rely on this mount-aware startup path. The oneshot unit does not monitor later disconnects or container crashes. Before unplugging a drive, stop the corresponding unit and verify containers have stopped. After reconnecting, confirm the UUID, start the unit and run `./lab check media` or `./lab check photos`. For manual deployments use `./lab stop media` and `./lab up media`. A stale binding requires stopping and starting the affected project.

## Performance and recovery

- Use `iostat -dx 5` from sysstat, `vmstat 5` and `cat /proc/pressure/io` to distinguish a brief startup burst from persistent queues and slow reads.
- Optional read limits are defined in [media.io.yaml](media.io.yaml) and [photos.io.yaml](photos.io.yaml). Set ROOT_DEVICE to the whole OS disk's persistent /dev/disk/by-id link on a supported Linux block I/O controller. Use this only when Docker storage and app state are on that disk. Each `up` resolves the link and applies Compose limits of 20 reads/s each for Sonarr and Radarr, 40 for PostgreSQL and 50 for ML. These example values may slow startup. Leave ROOT_DEVICE empty to omit limits. Inspect `docker inspect --format '{{json .HostConfig.BlkioDeviceReadIOps}}' CONTAINER` and the container's cgroup io.max after deployment.
- Check `./lab check core`, `./lab check media` and `./lab check photos` for container state, storage and selected HTTP endpoints. Use `docker compose -p lab-media -f media.yaml logs --tail 50` for diagnostics. Check web sign-ins and actual playback separately.
- Back up .env, state/, media files, photo files and Docker volumes. Use the [Immich backup and restore procedure](https://docs.immich.app/administration/backup-and-restore/) for a consistent database and asset backup. Record image digests and test restoration on a separate machine. Git alone cannot restore personal content.
- For upgrades, read upstream release notes, back up first and pin versions or digests for repeatability. Several services track moving stable or latest tags. Pull with e.g. `docker compose -p lab-media -f media.yaml pull`, then rerun the launcher. Avoid volume deletion when troubleshooting.

## Moving to another host

1. Save a private inventory of the running images with `docker ps --format '{{.Image}}'` and record the corresponding digests using `docker image inspect`. For an offline rebuild, use [docker image save](https://docs.docker.com/reference/cli/docker/image/save/) on reviewed upstream images, then load the archive privately on the target. Images exclude named volumes and bind-mounted content.
2. Restore the matching kit revision and your private .env on the target before launching. Keep the database password paired with the restored database. Update paths, UUIDs, numeric ownership and ROOT_DEVICE for the new hardware.
3. Restore application data and named volumes using their original project names (lab-core, lab-media and lab-photos). Restore Immich using its version-specific procedure. Re-enrol the host in Tailscale and generate fresh SSH host keys on a new OS.
4. Start one project at a time. Test a Home Assistant login, sample playback, photo download, a remote desktop login and an authenticated share read. Keep the source and backups until the new host passes these checks.

## Contributing

Run `./test.sh` for offline configuration checks with temporary credentials. It validates both disk policies, loopback bindings, expected service counts and missing-drive rejection without starting containers. Review staged changes for secrets. Keep real .env files, logs, database dumps, device identifiers and screenshots private.

[MIT license](LICENSE) for the kit. Upstream images and applications retain their own licenses.
