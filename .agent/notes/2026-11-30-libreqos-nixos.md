# LibreQoS on trantor: NixOS support and deployment options

Date: 2026-11-30. Status: research only. No package, service, network, or VM configuration was
changed.

## Finding

Native NixOS installation is available. The running system's nixpkgs revision and the current
checkout both contain `services.libreqos` and package **LibreQoS 2.2**. The initial Ubuntu-only
assessment was therefore too broad.

The important qualification is that the NixOS module packages **v2.2**, while the current upstream
documentation describes **v3**. These are different dataplanes with different configuration and host
requirements. Nixpkgs support also does not imply that the LibreQoS vendor supports NixOS as a
production operating system.

Primary sources:
[NixOS module at the running system's nixpkgs revision](https://raw.githubusercontent.com/NixOS/nixpkgs/2786a2a72088ecf32aea5b3ec52099e6a7cff78f/nixos/modules/services/networking/libreqos.nix),
[LibreQoS 2.2 package definition](https://raw.githubusercontent.com/NixOS/nixpkgs/2786a2a72088ecf32aea5b3ec52099e6a7cff78f/pkgs/by-name/li/libreqos/package.nix),
and
[current v3 installation documentation](https://libreqos.readthedocs.io/en/latest/docs/v3/install.html).

## When NixOS support arrived

Nixpkgs PR [#549846, `libreqos: init at 2.2`](https://github.com/NixOS/nixpkgs/pull/549846) was
opened on 2026-08-06 and merged on 2026-10-19. It added the package, NixOS module, VM test, and
release-note entry. The
[NixOS 26.11 release notes](https://raw.githubusercontent.com/NixOS/nixpkgs/nixos-unstable/nixos/doc/manual/release-notes/rl-2611.section.md)
list LibreQoS as a new module available through `services.libreqos`.

This is therefore recent, official nixpkgs integration on the 26.11/unstable line used by trantor,
not a third-party flake and not an old stable-branch feature. Upstream released
[LibreQoS 2.2](https://github.com/LibreQoE/LibreQoS/releases/tag/v2.2) on 2026-08-18.

The package declares `x86_64-linux` and `aarch64-linux` support. Its ordinary package test suite is
disabled because those tests expect a configured system; the separate NixOS VM test described below
is the relevant integration check.

## Do not mix the v2.2 and v3 instructions

| Property              | Nixpkgs LibreQoS 2.2                                          | Current upstream LibreQoS v3                                   |
| --------------------- | ------------------------------------------------------------- | -------------------------------------------------------------- |
| Dataplane             | XDP plus Linux queueing and CAKE                              | DPDK bridge plus CAKE                                          |
| Installation          | Native `services.libreqos` module                             | APT packages on Ubuntu Server 26.04 or 24.04                   |
| Main configuration    | `/etc/lqos.conf`, generated from `services.libreqos.settings` | `/etc/libreqos/lqos.conf`, managed by `lqos_setup`             |
| Services              | `lqosd.service` and `lqos_scheduler.service`                  | `libreqos-lqosd`, `libreqos-scheduler`, and `libreqos-bridge`  |
| Minimum memory detail | No v3 hugepage reservation applies                            | At least 3072 x 2 MiB hugepages (6 GiB), plus the OS and WebUI |

The v3 documentation lists only Ubuntu Server 26.04/24.04 and physical or virtual machines. It must
not be used as a native NixOS installation guide for the v2.2 package. An Ubuntu VM remains the
straightforward evaluation path specifically for **v3**. See the
[v3 requirements](https://libreqos.readthedocs.io/en/latest/docs/v3/requirements.html).

## What the NixOS module provides

The module exposes four options: `enable`, `package`, `openFirewall`, and a freeform TOML `settings`
attribute set. Its assertions require exactly one of `bridge` or `single_interface`, a valid
`node_id` (derived from `networking.hostId` when available), and a WebUI listen address with a valid
port.

The module:

- installs the package and starts `lqosd` plus `lqos_scheduler`;
- renders `/etc/lqos.conf` and restarts the services when it changes;
- stores mutable runtime data under `/var/lib/libreqos`;
- creates empty `network.json` and `ShapedDevices.csv` files when they are absent;
- optionally opens the WebUI TCP port, whose default listen port is 9123;
- permits declarative `network.json` and `ShapedDevices.csv` files through systemd-tmpfiles symlinks
  when the WebUI or an integration should not own those files.

These behaviors come directly from the
[NixOS module source](https://raw.githubusercontent.com/NixOS/nixpkgs/113c61690ba6e41a3ad5d24e97c0e34f87667543/nixos/modules/services/networking/libreqos.nix).

Nixpkgs also has a
[native NixOS VM test](https://raw.githubusercontent.com/NixOS/nixpkgs/113c61690ba6e41a3ad5d24e97c0e34f87667543/nixos/tests/libreqos.nix).
It creates two veth interfaces, enables the module, and checks both services, XDP attachment, CAKE
queue disciplines, generated queue state, the WebUI, and user management. The test VM uses two cores
and 4096 MiB of RAM; that is smoke-test sizing, not a production recommendation. The test has not
been run locally during this research.

## Fit with trantor

Local inspection on 2026-11-30 found:

| Resource        | Current state                                   | Consequence                                      |
| --------------- | ----------------------------------------------- | ------------------------------------------------ |
| CPU             | Ryzen 9 9950X3D, 16 physical cores, 32 threads  | More than enough for an isolated functional test |
| RAM             | 60 GiB total                                    | Enough for native v2.2 testing or a VM           |
| Root filesystem | About 157 GiB available                         | Enough for test images and state                 |
| KVM             | `/dev/kvm` available                            | Hardware-accelerated VMs are possible            |
| libvirtd        | Existing feature flag is disabled               | Not needed for the native NixOS v2.2 module      |
| `net0`          | Realtek RTL8126, `r8169`, currently down        | Physical compatibility remains unverified        |
| `net1`          | Aquantia AQC113, `atlantic`, active primary LAN | Must not be touched by an initial test           |
| `br0`           | Existing local NAT bridge for VMs               | Available if a VM-based test is chosen           |

Neither physical NIC appears in the officially supported NIC lists for v2 or v3. The archived v2
requirements allow that other NICs may work, but require suitable multi-queue and XDP support for
high throughput and limit vendor support to listed models. `ethtool -l` returned
`Operation not supported` for both local interfaces, so that check did not establish their queue
capabilities. Source:
[archived v2 hardware requirements](https://libreqos.readthedocs.io/en/latest/docs/v2.0/requirements.html).

This is not a blocker for a veth-based functional test. It is a reason not to promise performance or
vendor-supported production operation on the onboard adapters without a separate hardware test.

## Recommended future validation

1. **First choice for native NixOS:** run the upstream `nixosTests.libreqos` scenario or an
   equivalent isolated NixOS VM with LibreQoS 2.2 and veth interfaces. This requires no system
   switch and no physical network changes.
1. Inspect the WebUI and create a small test topology and circuit. Confirm scheduler health rather
   than treating a loading dashboard as proof that shaping works; this distinction is explicit in
   the
   [upstream v2 quickstart](https://libreqos.readthedocs.io/en/latest/docs/v2.0/quickstart.html).
1. Generate traffic through the isolated dataplane and verify the expected CAKE queues and
   per-circuit limits.
1. Only after that result, decide between a limited physical pilot, a dedicated shaper, and an
   Ubuntu VM for v3. Any change involving `net0`, `net1`, the default route, or the live LAN
   requires a separate design and approval.

For a host-native service experiment later, the safe boundary is a loopback-only WebUI,
`openFirewall = false`, and dedicated test interfaces. Enabling the service directly on either live
physical interface is not the first step.

## Licensing

The Nixpkgs package marks LibreQoS as GPL-2.0-only. The vendor currently advertises self-hosted
shaping without a license for up to 1,000 subscribers, with commercial layers above that and for
optional products. Recheck the applicable version and circuit limit before deployment:
[LibreQoS deployment](https://libreqos.com/deploy).

## Decision record

- **Native NixOS is possible:** use `services.libreqos`, currently packaging v2.2.
- **The initial experiment does not need Ubuntu:** an isolated NixOS VM test is the cleanest native
  validation.
- **Ubuntu remains relevant for v3:** the current v3 APT/DPDK documentation does not describe NixOS.
- **No live network rollout is justified yet:** physical NIC compatibility, topology, management
  access, bypass behavior, and rollback remain to be tested.
