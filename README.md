# NovaGKI

GKI kernels for Android devices on Linux 5.10, 5.15, 6.1, 6.6 and 6.12, with FinaSU, BakaSU or SukiSU Nova root, SuSFS hiding, KMI-safe hardening and performance tuning.

> [!NOTE]
> **Based on [GKID Kernels](https://github.com/ahmed-alnassif/GKID-Kernels) by [Ahmed Al-Nassif](https://github.com/ahmed-alnassif).**
> NovaGKI is a fork of GKID's `dev` branch at [`ef6c99d`](https://github.com/ahmed-alnassif/GKID-Kernels/commit/ef6c99dc6fc10f120cc02c37e721ab959a2fbd9c) (October 2026). Most of the build system, patches and configs come from GKID; [What's different from GKID](#whats-different-from-gkid) lists what changed here. For the original project, its releases and its community, go to GKID.

## Will it work on my device?

These are GKI kernels: one image per kernel line, for every device whose stock kernel is a GKI kernel on that line. No device-specific source is needed.

| Linux | Android | GKI KMI | `uname -r` contains |
|---|---|---|---|
| 5.10 | 12 | `android12-5.10` | `5.10.` and `android12` |
| 5.15 | 13 | `android13-5.15` | `5.15.` and `android13` |
| 5.15 | 14 | `android14-5.15` | `5.15.` and `android14` |
| 6.1 | 14 | `android14-6.1` | `6.1.` and `android14` |
| 6.6 | 15 | `android15-6.6` | `6.6.` and `android15` |
| 6.12 | 16 | `android16-6.12`, KMI generation 7 | `6.12.` and `android16-7` |
| 6.12 | 16 | `android16-6.12`, KMI generation 6 (`gen6-6.12` zips) | `6.12.` and `android16-6` |

Check Settings → About phone → Kernel version, or run `uname -r`, and download the zip for the matching line. The two 5.15 lines are told apart by the Android number: `android14-5.15` zips have `android14` in their name, for example `…-android14-5.15.226.zip`. The Android number in the kernel version is the release the kernel was built for, which can be older than the Android version your phone runs now. The number after the Android number is the KMI generation: `6.12.81-android16-6-…` is generation 6. Google changed most symbol checksums when it moved android16-6.12 from generation 6 to 7 (at 6.12.97), so a 6.12 phone needs the zip for its generation: `…-gen6-6.12.92.zip` for generation 6, the plain `…-6.12.122.zip` for generation 7. On the other lines, every Google release since mid-2025 has the generation NovaGKI builds. The installer stops if your phone's kernel isn't on the zip's Linux version, or if its version names a different Android number or KMI generation than the zip's (for example an `android13-5.15` zip on a phone running `5.15.149-android14-11-…`, or a generation 7 6.12 zip on `6.12.81-android16-6-…`).

> [!IMPORTANT]
> Only the KMIs in the table are built. Devices on `android13-5.10` have the same Linux version as `android12-5.10` but a different KMI, so there's no NovaGKI zip for them. The installer checks against the stock kernel in the boot image it replaces, so it also picks right when you install to the other slot after a system update, even one that moves the phone to a new Linux version. When NovaGKI is already in that slot, it goes by the running kernel instead, which only reports its KMI if it's a stock kernel or a NovaGKI STOCK_NAME build. Over a kernel that doesn't, such as a NovaGKI build without STOCK_NAME (`-NovaGKI-rN-…`), it lets you flash. On 5.10 and 5.15, where one Linux version has two KMIs, and on 6.12, which has two generations, it also tells you it couldn't check, so pick the zip for your phone's original KMI and generation.

Every line builds from AOSP's GKI kernel source.

> [!WARNING]
> Back up your stock `boot.img` before flashing. If a build doesn't boot, flashing it back from recovery or fastboot is the way out.
>
> From v26.12.16-r51 on, the installer also copies the boot image it replaces to `/sdcard/NovaGKI/` (next to the zip if it can't write there), named after the kernel in it, for example `boot_a-5.15.149-android14-11-g…-ab12345.img`. It keeps one copy per kernel and doesn't copy NovaGKI's own images, STOCK_NAME builds included, so the copy of your stock boot image stays there when you flash later releases. Copy it to a computer too: a phone that doesn't boot can't give it to fastboot (`fastboot flash boot_a <file>`, with your slot). Sideloaded installs can't keep a copy.

## Variants

Each release has one zip per variant for each kernel line, named `NovaGKI-<variant>-<release>-<Linux version>.zip`:

| Variant | Root | Manager app | NoMount |
|---|---|---|---|
| **FinaSU+SuSFS** | [FinaSU](https://github.com/LyraVoid/FinaSU) | [FinaSU manager](https://github.com/LyraVoid/FinaSU/releases) | FinaSU's own driver, loaded by FinaSU |
| **BakaSU+SuSFS** | [BakaSU](https://github.com/Baka-SU/BakaSU) | [BakaSU manager](https://github.com/Baka-SU/BakaSU) | Built in when the release notes list it as enabled |
| **SukiSU-Nova+SuSFS** | [SukiSU Nova](https://git.nya.shirkneko.top:20003/shirkneko/SukiSU) (its `builtin` branch, which has SuSFS) | [SukiSU Nova manager](https://git.nya.shirkneko.top:20003/shirkneko/SukiSU/releases) | Built in when the release notes list it as enabled |

All of them include SuSFS v2.4.0, Baseband Guard, NTSync, BBRv3 and the hardening and hiding changes below. Only SukiSU Nova has KPM; it is off by default and enabled with the `KPM` build option (the patched image needs flash-testing on your device first).

Releases are named `vYY.MM.DD-rN` on the [Releases](../../releases) page. Tested builds are full releases (the one marked Latest); test builds are pre-releases. `N` counts up from the highest release there is, so it only skips the numbers of pre-releases that were deleted.

## Installing

1. Download the zip for your kernel line and variant from [Releases](../../releases).
2. Flash it with one of:
   - your root manager's **Install AnyKernel3** option (FinaSU and BakaSU have it)
   - a custom recovery (TWRP, OrangeFox, …)
   - a kernel flasher app
3. Reboot and install the manager app for that variant. The FinaSU and SukiSU Nova kernels trust only their official managers.

### Switching between variants

You can flash one variant over the other from the running manager. Afterwards:

- **Manager:** install the new variant's manager. The old one won't control root any more.
- **NoMount:** use one source.
  - If [maxsteeel's NoMount](https://github.com/maxsteeel/nomount) module was installed while NoMount was built into your kernel, the module deleted its own driver during install. FinaSU steps aside for that module, so on a FinaSU kernel neither driver loads.
  - Fix it by reinstalling the module, or by uninstalling it and choosing NoMount in FinaSU's mount settings.
- **FinaSU's NoMount and hiding:** every app sees module files until you exclude it. Go to NoMount → **Excluded apps** → **Follow app profiles** → **Save** to hide them from non-root apps, as the default mount mode does. Repeat after installing apps or changing profiles.
- **SuSFS settings:** [ReSuSFS](https://github.com/ahmed-alnassif/ReSuSFS) works on every variant. FinaSU and SukiSU Nova also have their own SuSFS page (FinaSU's does nothing until you configure it). Use one or the other so they don't overwrite each other.

## Checking a download

Each zip's SHA-256 is in the release's `checksums.txt`. Releases from v26.12.16-r51 on also carry a signed attestation that the zip was built by this repository's workflow, from the commit the release names. Check one with the [GitHub CLI](https://cli.github.com/) (for older releases it reports that it found no attestation):

```sh
gh attestation verify NovaGKI-FinaSU+SuSFS-<release>-<version>.zip --repo corruptnova/NovaGKI
```

## Checking a flashed build

[`scripts/post-flash-check.sh`](scripts/post-flash-check.sh) runs on the phone as root. It reports PASS, FAIL or SKIP for each of these:

- the running kernel is this build
- vendor modules match the kernel's symbol versions and load without `Unknown symbol` errors
- the wakelock cap
- the unicode path fix
- `/proc/config.gz` hiding
- s2idle
- SysV IPC on DroidSpaces and NetHunter builds

```sh
adb push scripts/post-flash-check.sh /data/local/tmp/
adb shell sh /data/local/tmp/post-flash-check.sh
```

Add `--suspend` to also check that the phone still suspends and resumes. A phone doesn't suspend while it's on USB, so start that check in the background, then lock the screen and unplug it until the wait is over (5 minutes by default):

```sh
adb shell "su -c 'nohup sh /data/local/tmp/post-flash-check.sh --suspend > /data/local/tmp/suspend-check.log 2>&1 &'"
adb shell "su -c 'cat /data/local/tmp/suspend-check.log'"
```

Suspend attempts that a wakeup event calls off, such as Wi-Fi traffic or an alarm about to go off, are listed with their causes but don't count as failures. The exit status is the number of failures.

## What's different from GKID

**Root**
- **FinaSU + SuSFS variant (new):** works with the official FinaSU manager app, with SuSFS inline hooks and preinit.
- **SukiSU Nova + SuSFS variant (new):** SukiSU Nova's `builtin` branch, which carries SuSFS's KernelSU side, with SuSFS inline hooks and KPM. Works with the official SukiSU Nova manager app. `CONFIG_KPM=y` only builds the bridge the manager talks to; the manager enables KPM only once the kernel image is patched with [KernelPatch](https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch). That patch is **off by default** and turned on with the `KPM` build option, because a KernelPatch image is entered by the Android bootloader rather than QEMU's direct kernel boot, so the boot test can't verify it — flash-test it on your device first. When on, the build patches the installer's copy of the image with `kptools` and a separate `kpimg` (not the all-in-one `patch_linux`, whose bundled kpimg is empty in current builds and boot-loops — [SukiSU_patch#15](https://github.com/SukiSU-Nova/SukiSU_patch/issues/15)), checks the kpimg has a real version first, and leaves the boot-tested image in `$OUTDIR` unpatched.
- **BakaSU SELinux types:** the types BakaSU injects (`ksu`, `ksu_file` and module types) are registered with SuSFS, so SELinux context probes such as Duck Detector's can't confirm them.

**Kernel source and compatibility**
- **6.1 source:** built from AOSP's `android14-6.1` instead of GKID's [GKI-Duchamp-6.1](https://github.com/ahmed-alnassif/GKI-Duchamp-6.1) device tree, so 6.1 gets the same patches as the other lines and AOSP fixes as soon as they land.
- **Security fixes first:** 6.1 and 6.6 build from the main GKI branches (`android14-6.1`, `android15-6.6`), which get Android security fixes first. GKID used `android15-6.6-lts` for 6.6.
- **Vendor modules load as on stock:** every line keeps stock GKI's KMI, so the symbol checksums your phone's vendor modules rely on match Google's exactly. Every build checks this, and stops if Google moved a line to a new KMI generation. A module that doesn't match is refused, as on stock; GKID's kernels load it anyway, which the `FORCE_LOAD` build option brings back.
- **AutoFDO:** 6.6 and 6.12 are optimized with the profile Google ships in the GKI tree.

**Security and hiding**
- **Hardening (KMI-safe):** heap memory is zeroed on free, the kernel stack offset is randomized on every syscall, and call-used registers are zeroed on return.
- **`/proc/config.gz`:** reports root-related options as not set (KernelSU, SuSFS, KPM, NoMount, Baseband Guard).
- **Unicode path fix:** paths containing zero-width characters (for example `Android/data` with a U+200B inside) no longer resolve to the real folder. This closes a known `Android/data` access bypass.

**Fixes**
- **Wakelock cap:** the 500 ms cap that GKID's README advertised is now applied. Userspace wakelocks without a timeout expire after 500 ms.
- **BBRv3:** now on every GKI line, as a separate `bbr3` algorithm next to stock BBR, without changing the TCP structures vendor modules use. It also fixes delivery-rate samples breaking after about 71 minutes of uptime, a crash when a connection's BBRv3 state isn't set up yet, and (6.12) ECN marks left on ACKs and retransmits.
- **Stock timer frequency:** 250 Hz, as stock GKI, instead of GKID's 300 Hz. Your phone's vendor drivers were built for 250 Hz, and on a 300 Hz kernel many of their timeouts run a sixth short (a 1 s wait lasts 833 ms).
- **SIMD `memcmp` removed on 6.1, 6.6 and 6.12:** it could corrupt a user thread's FP/SIMD registers.
- **No 6.1 readahead panic:** GKID's 6.1 builds can reboot with a kernel panic in `do_page_cache_ra` when an app prefetches files, for example opening WeChat or a game booster ([GKID issue #61](https://github.com/ahmed-alnassif/GKID-Kernels/issues/61)). GKID's 6.1 tree checks a page-cache lookup for an error, but on 6.1 a missing page comes back as NULL, which then gets written to. NovaGKI's 6.1 builds from AOSP's `android14-6.1`, which checks for NULL.

## What's inside

**Performance**
- MGLRU forced on (5.15 and later; 5.10 doesn't have it)
- schedutil and ondemand governors
- mq-deadline I/O scheduler
- Optimized arm64 memory routines
- Scheduler tweaks: CPU scan order, `CACHE_HOT_BUDDY` off
- NTSync driver for Windows games and apps in Winlator and GameHub

**Storage**
- F2FS: 50 ms urgent GC sleep, shorter uncongestion timeout, larger `min_fsync_blocks`
- ext4: longer default commit age, so fewer writes

**Battery**
- 500 ms wakelock cap
- 1 s freezer timeout
- Minimized alarm wakeups
- s2idle wake-attempt gate
- Less log spam

**Networking**
- BBRv3 as the default congestion control, plus Westwood+
- FQ-CoDel and FQ
- IP sets
- IPv4 and IPv6 NAT
- IPsec
- Extra netfilter targets and matches for firewalls and tethering

**Security**
- SuSFS v2.4.0: hides paths, mounts, kstat, memory maps and KernelSU/SuSFS symbols; spoofs uname and cmdline/bootconfig; supports open redirect
- Baseband Guard: blocks unauthorized writes to critical partitions
- The hardening above

**Optional features** (the release notes list which ones a release includes)
- **DroidSpaces:** Linux containers (SysV IPC, namespaces, devtmpfs, netfilter for UFW and Fail2ban)
- **NetHunter:** monitor mode and packet injection, Realtek rtw88 and other USB Wi-Fi drivers, Bluetooth HCI, SDR. Wireless drivers built as modules ship as a separate `WirelessKSU` module zip. The rtw88 driver comes from [our fork](https://github.com/corruptnova/rtw88) of [lwfinger/rtw88](https://github.com/lwfinger/rtw88), built in the tree with the Kconfig and Makefile in `kernel-patches/nethunter/rtw88`. On 5.10 and 5.15, which lack two newer kernel APIs the driver calls (`ieee80211_purge_tx_queue()` and the 2-argument `device_get_mac_address()`), the build gives it equivalents of both.
- **NoMount:** built into BakaSU and SukiSU Nova kernels (FinaSU loads its own)

### Switching TCP congestion control

The change lasts until reboot:

```sh
su -c "sysctl -w net.ipv4.tcp_congestion_control=westwood"   # Westwood+, can do better on Wi-Fi and mobile data
su -c "sysctl -w net.ipv4.tcp_congestion_control=bbr3"       # BBRv3, the default
su -c "sysctl -w net.ipv4.tcp_congestion_control=bbr"        # stock BBR (v1)
```

To make it permanent, put the command in a script in `/data/adb/service.d/`.

### Boot state spoof

Builds with the `BOOT_SPOOF` input on (off by default; the release notes say when it's on) add `androidboot.verifiedbootstate=green androidboot.vbmeta.device_state=locked androidboot.flash.locked=1` ([`configs/bootspoof.cmdline`](configs/bootspoof.cmdline)) to the end of GKI's own built-in kernel command line. Android's init reads the command line before the bootconfig where the bootloader puts the real state, and a `ro.` property can only be set once, so `ro.boot.verifiedbootstate`, `ro.boot.vbmeta.device_state` and `ro.boot.flash.locked` report a locked bootloader from the start. Unlike a `resetprop` module run after boot, that doesn't leave holes in the property area for detectors to find. Check `getprop ro.boot.verifiedbootstate` reads `green` before removing such a module.

- **Verity:** Android still mounts system and vendor knowing the bootloader is unlocked, but later checks see a locked phone. A partition mounted later with verified boot is then checked strictly, so it won't mount if vbmeta was flashed with verity or verification disabled (`fastboot --disable-verity`). Don't use this build on such a phone.
- **OEM unlocking:** the bootloader only unlocks while **OEM unlocking** is on in Developer options. Settings normally greys it out on an unlocked phone, but this build makes it think the bootloader is locked, so it lets you turn it off. Leave it on. Like any custom kernel, this one won't boot if the bootloader is relocked, and with OEM unlocking off you couldn't unlock it again to recover.
- **Older bootloaders** that pass the boot state on the command line themselves, rather than in bootconfig, come first, so their real value wins.
- **`/proc/cmdline`** shows the added parameters while `/proc/bootconfig` has the real values. Apps can't read either, but root can. SuSFS builds can show a consistent replacement once SuSFS's command line spoof is set up.

## Building

Builds run on GitHub Actions. Open the Actions tab, select **NovaGKI Builder** ([`.github/workflows/build.yml`](.github/workflows/build.yml)) and click **Run workflow**. Every `kernel` run publishes a release with all the lines it built: a pre-release by default, or a full release marked Latest with `PRERELEASE` off. Its number is one more than the highest release, so failed runs and deleted pre-releases don't use numbers up; a pre-release that's kept keeps its number, so it can be made a full release as it is. The release goes on the commit that was built. GitHub only lets the workflow release a commit that changes a workflow file while a branch points at it, so a run keeps a temporary `ci/release-vYY.MM.DD-rN-runM` branch on that commit from its start until the release is out; it also reserves the number while the run builds. That way merging into the branch during a build doesn't stop the release. Jobs run two at a time, so an `All` run (18 jobs: three variants for each of the six lines) takes about nine times as long as one variant on one line.

| Input | Default | What it does |
|---|---|---|
| `TODO` | `kernel` | `kernel` builds and releases; `defconfig` only exports the generated config |
| `TEST` | `no` | `yes` runs the pipeline without compiling. Its release holds placeholder zips, so it's always a pre-release, whatever `PRERELEASE` says |
| `LTO` | `fullLTO` | `fullLTO`, `thinLTO` or `noneLTO`. 6.12 always builds without LTO, to match GKI's symbol checksums |
| `KERNEL_VERSION` | `All` | Kernel line to build: `All`, `5.10`, `5.15` (`android13-5.15`), `android14-5.15`, `6.1`, `6.6`, `6.12` or `gen6-6.12` (android16-6.12 at KMI generation 6) |
| `CLEAN_LTO_CACHE` | on | Clears the ThinLTO cache first |
| `DROIDSPACES` | on | DroidSpaces support |
| `NH` | on | NetHunter drivers and patches |
| `NM` | off | Builds NoMount into BakaSU and SukiSU Nova kernels (FinaSU always uses its own) |
| `AUTOFDO` | on | Uses the in-tree AutoFDO profile |
| `HARDENING` | on | KMI-safe hardening |
| `STOCK_NAME` | off | Reports a stock GKI-style kernel release |
| `BOOT_SPOOF` | off | Adds parameters to the kernel's built-in command line that report a locked bootloader and a verified (green) boot. See [Boot state spoof](#boot-state-spoof) |
| `KPM` | off | SukiSU Nova only: patch the image with KernelPatch so the manager enables KPM module loading. A patched image boots only from a real bootloader, not the QEMU test, so flash-test it on your device before relying on it |
| `STOCK_VERSION` | empty | With `STOCK_NAME`: a stock `Linux version …` line, or just a release suffix, to copy from |
| `FORCE_LOAD` | off | Loads vendor modules whose symbol versions don't match the kernel, instead of refusing them. Only for a phone whose maker changed the KMI: a mismatched module can crash the phone |
| `PRERELEASE` | on | Publishes a pre-release; off publishes a full release marked Latest, unless a build failed: then it's a pre-release too, and the last complete release stays Latest |
| `BOOT_TEST` | `strict` | Boots each kernel in QEMU and checks its features. `strict` fails the build and leaves that kernel out of the release, `warn` only reports a failure, `off` skips it |

To clear out test builds, run **Clean up pre-releases and old caches** ([`.github/workflows/delete-prereleases.yml`](.github/workflows/delete-prereleases.yml)). It only lists what it would delete unless `DRY_RUN` is off:
- **`PRERELEASES`:** every `vYY.MM.DD-rN` pre-release and its tag, including those from full builds with failures, never full releases. Also builds' leftover `ci/release-*` branches (a build whose release failed leaves one), except those of builds still running or finished within the last day, whose release can still be re-run.
- **`CCACHE`:** the compiler caches on the `ci-ccache-store` release for build variants the builder no longer builds. It works out the current variants from the builder's own build matrix, so their caches stay.

To check that GitHub's runners can reach a source on another server, and get a copy of its current code, run **Fetch a source repository** ([`.github/workflows/fetch-source.yml`](.github/workflows/fetch-source.yml)) with the repository's URL (by default SukiSU Nova's self-hosted one) and, optionally, a branch, tag or commit. The run's summary says whether it got through, and its artifact holds the source with its last 100 commits and every branch and tag, for 7 days.

`build.sh` also reads these environment variables:

| Variable | What it does |
|---|---|
| `FINASU_REF` | FinaSU branch or tag to build (default `dev`) |
| `RTW88_REF` | rtw88 branch, tag or commit to build, from [corruptnova/rtw88](https://github.com/corruptnova/rtw88) (default `master`) |
| `SUKISU_NOVA_REF` | SukiSU Nova branch, tag or commit to build (default `builtin`, which has SuSFS). Its source is only on its [self-hosted server](https://git.nya.shirkneko.top:20003/shirkneko/SukiSU): the GitHub copy is out of date, so a build that can't reach the server fails |
| `SUKISU_NOVA_CLONE_WAITS` | Seconds to wait between tries when SukiSU Nova's server fails the clone (default `30 60 120 180 240 300`: 7 tries over about 15 minutes; empty for a single try). A clone that stalls below 1 KB/s for 2 minutes counts as a failed try |
| `PAHOLE_REPOS` | Where to clone pahole (the tool that writes the kernel's BTF type information) from, tried in order, twice each, with each try stopped after `PAHOLE_CLONE_TIMEOUT` seconds (default 180). Default: kernel.org, then its GitHub mirror [acmel/dwarves](https://github.com/acmel/dwarves). A build that gets pahole from neither stops, except on 5.10, whose GKI has no BTF |
| `KPTOOLS_URL` | The `kptools` patch tool that injects KPM into a SukiSU Nova image (default: the pinned [SukiSU-Nova release](https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch/releases)) |
| `KPTOOLS_SHA256` | Expected sha256 of `KPTOOLS_URL` (default matches it). Set it to match a custom URL, or empty to skip the check |
| `KPIMG_URL` | The `kpimg` runtime `kptools` embeds (default: the pinned SukiSU-Nova release). Change it (with `KPIMG_SHA256`) if the manager reports KPM unsupported because its kpimg ABI differs |
| `KPIMG_SHA256` | Expected sha256 of `KPIMG_URL` (default matches it). Set it to match a custom URL, or empty to skip the check |
| `FINASU_CERT_SIZE`, `FINASU_CERT_HASH` | Manager certificate to trust; skips the APK download |
| `PATCH_STRICT=true` or `false` | Whether one of NovaGKI's own patch steps that doesn't apply (BBRv3, the unicode fix, NTSync, the NetHunter patches, …) fails the build, once all of them have run. Default: on. A patch that only applies with fuzz is listed as a warning in the run's summary |
| `KMI_STRICT=true` or `false` | Whether a changed or missing symbol that vendor modules use fails the build. Default: on for every line |

A full-LTO kernel's final link needs about twice the runner's 16 GB of RAM. `build.sh` gives the runner a 32 GB swapfile with zswap in front of it (swapped-out memory is kept compressed in RAM before going to disk), and runs the build in a cgroup whose `memory.high` is 2 GiB below the runner's RAM, so the build is swapped out rather than the GitHub runner's own process, which GitHub would otherwise lose. Each build's RAM, swap and zswap use is sampled into `memory-<line>-<variant>.csv` in the build artifacts and summarized in the log, with a warning when the build swapped more than 1 GiB to disk.

After each build, the KMI check compares the kernel's exported symbols with Google's GKI ABI and saves the full list as `kmi-report-<line>-<variant>.txt` in the build artifacts.

Then the boot test boots the new kernel in an emulated arm64 machine (QEMU) with a small busybox ramdisk, and checks that it reaches userspace without a crash and with the build's features working:
- **Kernel and root:** the right kernel release; KernelSU, SuSFS, NoMount and Baseband Guard started; the root and hiding options reported as not set in `/proc/config.gz`.
- **Security modules:** every one the build enables is active.
- **Features:** BBRv3 as the default (expected wherever the line has a BBRv3 patch), NTSync (Wine's semaphore, mutex, event and wait calls work, not just `/dev/ntsync` exists), `/dev/ashmem`, heap zeroing on free, the wakelock cap and SysV IPC.
- **Unicode path fix:** on a casefolded ext4 image, `ANDROID/DATA` finds `Android/data` but `Android<U+200B>/data` and `Android<U+200D>/data` don't.
- **Modules:** a module from the build loads.

The serial log is saved as `boot-test-<line>-<variant>.log` in the build artifacts. A boot takes a few seconds. It catches kernels that don't boot or lost a feature, not problems specific to one phone.

`build.sh` also supports the Vanilla, KernelSU, Compat and NoDS variants. To build those, add their names to `VARIANTS` and turn on the matching `BUILD_*` flag in the workflow's matrix step.

## Credits

- [GKID Kernels](https://github.com/ahmed-alnassif/GKID-Kernels) by [Ahmed Al-Nassif](https://github.com/ahmed-alnassif): the original project this is based on, plus [GKI-Duchamp-6.1](https://github.com/ahmed-alnassif/GKI-Duchamp-6.1), [AK3-GKID](https://github.com/ahmed-alnassif/AK3-GKID) and [ReSuSFS](https://github.com/ahmed-alnassif/ReSuSFS). You can [support his work here](https://github.com/ahmed-alnassif/GKID-Kernels#-support-this-project).
- [SuSFS](https://gitlab.com/simonpunk/susfs4ksu) by simonpunk
- [FinaSU](https://github.com/LyraVoid/FinaSU) by LyraVoid
- [BakaSU](https://github.com/Baka-SU/BakaSU)
- [KernelSU](https://github.com/tiann/KernelSU) by tiann
- [NoMount](https://github.com/maxsteeel/nomount) by maxsteeel
- [Baseband Guard](https://github.com/vc-teahouse/Baseband-guard)
- [WildKernels kernel patches](https://github.com/WildKernels/kernel_patches): NTSync and the hiding patch review
- fake `config.gz` patch by fatalcoder524; wakelock timeout patch by Panchajanya1999
- BBRv3 by Google's BBR team; KMI-safe backports based on fatalcoder524's
- [GKI_FinaSU](https://github.com/muling0721/GKI_FinaSU) by muling0721: the FinaSU manager certificate extractor
- [AnyKernel3](https://github.com/osm0sis/AnyKernel3) by osm0sis, as set up for GKI kernels in [AK3-GKID](https://github.com/ahmed-alnassif/AK3-GKID) (the installer in `ak3/` is a copy of it)
- [rtw88](https://github.com/lwfinger/rtw88) by Larry Finger and contributors: the Realtek Wi-Fi driver NetHunter builds use
- [Neutron Clang](https://github.com/Neutron-Toolchains); Google's [prebuilt clang](https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86) for 6.12
- DroidSpaces kernel config by [ravindu644](https://github.com/ravindu644)

## License

GPL-3.0, the same as GKID. See [LICENSE](LICENSE).
