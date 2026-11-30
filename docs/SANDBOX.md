# Orvix Sandbox

A disposable Linux desktop. Every session boots a read-only base image through
a brand-new copy-on-write overlay, and ending the session deletes that overlay.
Nothing the guest does survives.

## Using it

```bash
orvix sandbox                    # is a session running?
orvix sandbox start              # a fresh session
orvix sandbox stop               # shut down and destroy it
orvix sandbox clean              # remove leftovers from a crash
orvix sandbox base               # where the base is, and whether it is sound
orvix sandbox install-base <url> # fetch a base image (qcow2)
```

Settings › System › Sandbox does the same with a button, the warning, and a
confirmation before ending a session.

## How a session works

1. `start` checks the base image is a qcow2 with no snapshots of its own.
2. The base is made read-only (`chmod a-w`), so a stray write cannot reach it
   even outside the VM.
3. `qemu-img create -b <base>` makes a new overlay. This is unconditional:
   there is no code path that reuses an overlay.
4. QEMU boots with only the overlay attached. The base is a backing file, never
   a drive of its own, so the guest has no path to it.
5. The session's pid, overlay path and console output live in
   `~/.local/state/orvix/sandbox/<pid>-<random>/`.
6. `stop` sends SIGTERM, waits `sandbox.shutdownTimeout` seconds (default 45),
   then SIGKILL, and only then deletes the directory. It verifies the directory
   is gone before reporting success.

The base image is never in the session directory, so no code path in `stop`,
`clean` or `destroy_session` can reach it.

## What is deliberately not there

- No host home directory, no 9p, no virtiofs, no clipboard or folder share.
- No SSH key or credentials passed to the guest.
- No file sync in either direction.
- No snapshot-as-session: every start runs `qemu-img create`.
- No persistent mode.

## Leftovers

A session killed by a crash or a host reboot leaves its directory behind. The
shell removes those when it starts (`clean` runs on load), and `orvix sandbox
clean` does it by hand. A session counts as live only when its pid exists **and**
that process's command line still names this session's overlay, so a recycled
pid is not mistaken for a running VM.

## The base image

The base must be a bootable disk in qcow2 format. `install-base` refuses an
`.iso`: installing an OS into a disk image has to happen first, and that is
not something this command should do silently.

`orvix sandbox base` warns when the image has no MBR/GPT signature and no boot
loader — such a VM boots to "No bootable device". The warning is not fatal,
since an image can be booted through another path.

An existing base is never replaced automatically: swap it by hand, with no
session running.

## Requirements

- `qemu-system-x86_64` and `qemu-img` (`pacman -S qemu-full`)
- `/dev/kvm` readable and writable
- about 4 GB of RAM free for the default guest
