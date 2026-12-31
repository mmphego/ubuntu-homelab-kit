# Ubuntu host setup

Run examples from this directory. Replace `lab-admin` with your existing
non-root Ubuntu login, `lab-host` with your host's MagicDNS name, and
`operator@example.com` with your Tailscale login. Keep console access until
you have verified remote access. Apply only the sections you need.

## Tailscale SSH

[Install Tailscale](https://tailscale.com/download) on the host and client. Adapt
[the example tailnet policy](tailnet-policy.example.json) in the admin console.
Check existing grants, ACLs and SSH rules for broader access to this host.
Omit TCP 445 from the grant if you skip Samba. Join the host to the tailnet,
assign `tag:lab-host` in the admin console and enable Tailscale SSH.

```sh
sudo tailscale up
sudo tailscale set --ssh=true
```

From a tailnet client, run `tailscale ssh lab-admin@lab-host` and complete the
identity check. When using a regular SSH client, verify the host key before
accepting it. Tailscale SSH manages TCP 22 on the host's Tailscale address.
Audit any separate OpenSSH listeners and router port forwards before relying
on tailnet-only access. [Tailscale SSH docs](https://tailscale.com/docs/features/tailscale-ssh)

## XFCE virtual desktop

Install `xfce4`, `dbus-x11`, `tigervnc-standalone-server` and
`tigervnc-tools`. As the Ubuntu desktop account, run `tigervncpasswd` and
choose a unique VNC password. Set the same account as `User=` in
[lab-vnc.service](lab-vnc.service).

```sh
sudo install -m 644 lab-vnc.service /etc/systemd/system/lab-vnc.service
sudo systemctl daemon-reload
sudo systemctl enable --now lab-vnc.service
```

Display `:1` creates a separate XFCE session and listens on loopback port 5901.
From the tailnet client, run the tunnel below and open
`127.0.0.1::5901` in TigerVNC Viewer. Use 127.0.0.1 and port 5901 in viewers
with separate fields. [TigerVNC manual](https://manpages.ubuntu.com/manpages/noble/man1/tigervncserver.1.html)

```sh
ssh -N -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:5901:127.0.0.1:5901 lab-admin@lab-host
```

## Cockpit and web apps

Install `cockpit`. Apply the
[socket drop-in](cockpit-listen.conf) to restrict the listener.

```sh
sudo install -Dm 644 cockpit-listen.conf /etc/systemd/system/cockpit.socket.d/listen.conf
sudo systemctl daemon-reload
sudo systemctl stop cockpit.service
sudo systemctl enable cockpit.socket
sudo systemctl restart cockpit.socket
```

From a tailnet client, forward the ports of the services you have enabled.

```sh
ssh -N -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:9090:127.0.0.1:9090 \
  -L 127.0.0.1:8080:127.0.0.1:8080 \
  -L 127.0.0.1:8096:127.0.0.1:8096 \
  -L 127.0.0.1:8123:127.0.0.1:8123 \
  -L 127.0.0.1:2283:127.0.0.1:2283 lab-admin@lab-host
```

Open `http://127.0.0.1:9090` for Cockpit over the encrypted SSH tunnel and
log in with a local Ubuntu account. Open the dashboard, Jellyfin, Home
Assistant and Immich using the corresponding local HTTP ports 8080, 8096,
8123 and 2283. Check listeners with `sudo ss -ltnp`.
[Cockpit listen settings](https://cockpit-project.org/guide/latest/listen.html)
[Cockpit TLS settings](https://cockpit-project.org/guide/latest/https.html)

## Storage by UUID

Identify the existing filesystems with
`lsblk -o PATH,SIZE,FSTYPE,UUID,MOUNTPOINTS`. Create `/srv/lab/media` and
`/srv/lab/photos`, then adapt [the fstab entries](fstab.example) to the
actual filesystems and append them to `/etc/fstab`. Back up the existing
file before editing. Test mounting each path individually.

```sh
sudo findmnt --verify
sudo systemctl daemon-reload
sudo mount /srv/lab/media
sudo mount /srv/lab/photos
findmnt -o TARGET,SOURCE,FSTYPE,UUID --mountpoint /srv/lab/media
findmnt -o TARGET,SOURCE,FSTYPE,UUID --mountpoint /srv/lab/photos
```

Confirm both reported UUIDs before starting dependent services. The
`nofail` option permits the host to boot with a disk missing. Guard
automatic starts of dependent services so they wait for their actual
mounts and cannot write into an empty directory on the system disk.

## Read-only Samba

Install `samba`. This example needs kernel-mode Tailscale with
`tailscale0` and a client version supporting `tailscale wait` on the host.
Use a dedicated Unix account and set a separate Samba password locally.

```sh
sudo adduser --system --no-create-home --group smb-reader
sudo smbpasswd -a smb-reader
testparm -s smb.conf.example
```

Give `smb-reader` filesystem read and directory traversal permissions for
the intended media only. Inspect the existing permissions before changing
them. For a fresh standalone Samba install, preserve the packaged
`/etc/samba/smb.conf` and replace it with the validated example. On an
existing server, review its shares and global options before adapting it.

```sh
sudo install -m 644 smb.conf.example /etc/samba/smb.conf
sudo install -Dm 644 smbd-lab.conf /etc/systemd/system/smbd.service.d/lab.conf
sudo systemctl daemon-reload
sudo systemctl disable --now nmbd.service
sudo systemctl enable smbd.service
sudo systemctl restart smbd.service
```

Connect via `smb://lab-host/media` (Windows `\\lab-host\media`) as
`smb-reader` using an SMB 3 client. Verify an authenticated download,
rejected anonymous login and denied creation in a designated test
directory. Check TCP 445 with `sudo ss -ltnp` and test access from outside
the tailnet. The example serves only the media library.

## zswap on GRUB

Confirm active backing swap with `swapon --show`. zswap caches swapped
pages in compressed RAM, trading CPU time and RAM for less backing-device
I/O. Inspect existing kernel arguments for duplicate zswap settings before
applying the [GRUB drop-in](90-lab-zswap.cfg). It enables zswap with a 10%
compressed pool cap.

```sh
sudo install -m 644 90-lab-zswap.cfg /etc/default/grub.d/90-lab-zswap.cfg
sudo update-grub
```

Reboot at an appropriate time and inspect `/proc/cmdline`,
`/sys/module/zswap/parameters/enabled` and
`/sys/module/zswap/parameters/max_pool_percent`. To restore the prior
arguments, remove the drop-in, regenerate GRUB and reboot.
[Kernel zswap docs](https://docs.kernel.org/admin-guide/mm/zswap.html)
