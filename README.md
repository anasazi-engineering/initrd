# Minimal Alpine Root Tree

This workspace includes a small bootstrap script that uses Alpine packages to assemble a root tree inside a staging directory.

## How it works

1. Download Alpine's `APKINDEX` for the selected release and architecture.
2. Resolve and download the matching `apk-tools-static` package.
3. Extract `apk.static` from that package.
4. Use `apk.static --root ... --initdb add ...` to install packages directly into your staging directory.

This works on a non-Alpine Linux host as long as `curl` and `tar` are available.
By default, package scripts are disabled so the build can succeed as an unprivileged user without attempting a `chroot`.

## Usage

```bash
./build-alpine-rootfs.sh out/rootfs
```

That installs a small base set:

- `alpine-baselayout`
- `busybox`
- `musl-utils`
- `ca-certificates`

To add packages explicitly:

```bash
./build-alpine-rootfs.sh out/rootfs \
  alpine-baselayout \
  busybox \
  ca-certificates \
  podman
```

To include the Podman runtime in the default package set:

```bash
PODMAN_RUNTIME=yes ./build-alpine-rootfs.sh out/rootfs
```

To target a different Alpine release or architecture:

```bash
ALPINE_VERSION=3.21 ALPINE_ARCH=aarch64 ./build-alpine-rootfs.sh out/rootfs
```

If you are building in a privileged environment and want package install scripts to run:

```bash
APK_SCRIPTS=yes ./build-alpine-rootfs.sh out/rootfs
```

## Notes

- The script writes Alpine repository configuration to `etc/apk/repositories` inside the staging directory.
- `apk.static` runs with `--allow-untrusted` because the bootstrap package is downloaded manually; package dependency resolution still comes from the selected Alpine repositories.
- With the default `APK_SCRIPTS=no`, post-install hooks and triggers are skipped. That is usually what you want for an initramfs or image staging tree.
- Podman pulls in a larger dependency set than the minimal bootstrap packages, so expect a noticeably larger root tree.
- Podman is not supported in an unprivileged `apk --root` staging build on this host because Alpine applies file capabilities/xattrs in its runtime stack. Use `PODMAN_RUNTIME=yes` only in a privileged build environment.
- If you want a more complete rootfs, add packages like `alpine-keys`, `apk-tools`, `busybox-binsh`, storage/network helpers for Podman, or your init/system utilities.

## Next step

After the tree is built, you can package it into an initramfs, OCI layer, or disk image depending on your downstream boot flow.