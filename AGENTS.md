# AGENTS.md — installing this driver on a user's QNAP NAS

This file is for AI agents (Claude Code, Codex, Cursor, Gemini CLI, …). A user typically gives you
this repository's link and says something like "install this driver on my QNAP". Follow this
runbook. Talk to the user in their language (most users of this repo write Chinese).

**What the project does:** makes a USB Wi‑Fi adapter with the Realtek RTL8852CU/RTL8832CU chip
(USB ID `0bda:c832`) work on QNAP QTS, shows it in the QTS UI (Network & Virtual Switch → Wi‑Fi),
and loads it at boot. `module/8852cu.ko` is prebuilt for one kernel. `install.sh` checks
compatibility and does the whole install. Run it **on the NAS**, from the repository root.

## Rules

1. **Never load the module unless `sh install.sh check` says `VERDICT=COMPATIBLE`**, or says
   `VERDICT=ABI_MATCH` and the user agreed after you explained it. The kernel has no module
   version checks, so a mismatched module is not rejected; it can crash the NAS. Do not
   insmod by hand, do not edit the version check in `install.sh` or `load-8852cu.sh`, do not
   try "just to see".
2. **No passwords in chat.** Never ask for the NAS password or the Wi‑Fi password. The user types
   their SSH password in their own terminal (or sets up key login), and types the Wi‑Fi password
   in the QTS web UI. Never print `/etc/config/wlan0_wpa_supplicant.conf` (it holds the Wi‑Fi key).
3. **Ask the user first** before: turning on the QTS autorun setting, rebooting the NAS,
   uninstalling, starting a rebuild (several GB of downloads and disk), or changing anything that
   `install.sh` does not change.
4. Change the system only through `install.sh`. Do not edit `/etc/config/*`, udev rules or
   `autorun.sh` by hand.
5. If a step fails in a way this file does not cover, stop and report the output. Don't improvise
   on a production NAS.

## Step 0 — get a shell on the NAS

- Commands need root. On QTS the `admin` account is root. Another account in the administrators
  group can use `sudo -i`.
- If you cannot run commands yourself (no SSH tool, no terminal access), give the user one short
  block of commands at a time and ask them to paste back the output.
- If SSH is off, the user turns it on in QTS: Control Panel → Network & File Services →
  Telnet / SSH → "Allow SSH connection". The SSH port is shown there; it is often not 22.
- The QTS shell is busybox: there is no `nohup`, `pkill` or bash process substitution. Use
  `setsid` for background jobs. Commands that wait (install) can take a few minutes, so use a
  long timeout (10 min).

## Step 1 — put the repository on the NAS

Keep it on the data volume, not in `/root` or `/tmp`: the QTS root filesystem is a RAM disk.

```sh
V=$(/sbin/getcfg SHARE_DEF defVolMP -f /etc/config/def_share.info)   # e.g. /share/CACHEDEV1_DATA
mkdir -p "$V/rtl8852cu-src" && cd "$V/rtl8852cu-src"
curl -fsSL https://github.com/kokojacket/qnap-rtl8852cu-wifi/archive/refs/heads/main.tar.gz | tar xzf -
cd qnap-rtl8852cu-wifi-main
```

If the NAS cannot reach GitHub (common in mainland China), download the ZIP or clone on the
user's computer and copy the folder to the NAS (File Station upload, SMB share, or `scp -r`).
Don't fetch the module from third-party mirrors. `check` verifies the module's md5 either way.

## Step 2 — check compatibility (read-only)

```sh
sh install.sh check
```

It prints `KEY=VALUE` lines and ends with `VERDICT=…`. Show the user the important lines
(model, QTS version, kernel, adapter, verdict) and act on the verdict:

| VERDICT | Meaning | What to do |
|---|---|---|
| `COMPATIBLE` | A kernel the module was tested on: the one it was built on (QTS 5.2.4.3079 build 20250321, X86_JASPERLAKE, `KERNEL=exact`), or a later build that was compared offline and then run (`KERNEL=tested`, `TESTED_ON=` says which): QTS 5.2.11.3683 build 20261114 on X86_JASPERLAKE, tested on a TS-464C2. | Go to step 3. |
| `ABI_MATCH` | Different QTS build whose kernel fits, but the module was not run on it. `ABI_EVIDENCE=` says why. Either five stock kernel modules (`cfg80211`, `mac80211`, `usbnet`, `mt76-usb`, `8021q`) are byte-identical to the tested kernel's (the same kernel config and headers for networking, wireless and USB), or this exact kernel build is listed in `install.sh` (`CHECKED_BUILDS`) as compared offline and the module has not run on it yet. Very likely to work, but not tested on this build. | Explain this to the user in plain words, including the small risk (worst case the driver fails to load or the NAS needs a reboot). Only if they agree: `sh install.sh install --accept-abi-match`. If the NAS is reachable only over this Wi‑Fi, ask the user to plug in a network cable first. |
| `KERNEL_MISMATCH` | Other kernel or other platform. | **Stop. Do not load the module.** Tell the user the prebuilt driver doesn't fit. Offer the rebuild route (see "Rebuilding" below) only as a larger, optional project. |
| `NO_ADAPTER` | No `0bda:c832` device on USB. | Ask the user to plug the adapter in, then run `check` again. The `USB_DEVICE=` lines list what is plugged in. If it shows a different Realtek ID, it is not supported by this repo. |
| `ADAPTER_IN_CDROM_MODE` | Adapter is still in its virtual CD-ROM mode (`0bda:1a2b`). QTS's udev rules switch it to Wi‑Fi mode on their own. | Wait 30 s and run `check` again. If it stays, ask the user to replug it. |
| `NOT_ROOT` | Not running as root. | Re-run as `admin`, or after `sudo -i`. |
| `REPO_INCOMPLETE` | Module missing or md5 wrong (damaged download). | Download the repository again. |
| `QTS_MISSING_COMPONENTS` / `NOT_QNAP` | Not a QTS system this was made for (e.g. QuTS hero or another OS). | Stop and tell the user. |

`DRIVER_LOADED=yes` together with `COMPATIBLE` means a previous install is already running; use
`sh install.sh status` to see what is in place before doing anything else.

## Step 3 — install and load

```sh
sh install.sh install                       # or: … install --accept-abi-match (ABI_MATCH, user agreed)
```

It copies the module and the loader to `<data volume>/rtl8852cu-wifi/` (`--dir /share/…` to
choose another place), loads the driver, creates `wlan0` and registers it with QTS
NetworkService. Usually it takes seconds; if QTS is busy, registration can take a minute or more. Success ends with `RESULT=OK`. Running it again is safe and does not interrupt an existing Wi‑Fi connection.

Then tell the user: **close and reopen "Network & Virtual Switch" in QTS, open Wi‑Fi, pick their
network and type the password there.** You don't need to (and must not) handle the Wi‑Fi password.

What `install` changes, so you can tell the user:

- files in the install dir: `8852cu.ko`, `load-8852cu.sh`, `logs/boot-load.log`
- the `8852cu` kernel module is loaded (until the next reboot)
- QTS NetworkService gets a new interface "USB Wi‑Fi" (`/etc/config/nm.conf`)
- a background process, `load-8852cu.sh band-watch` (the 5 GHz watcher, see below), unless
  `PREFER_5G=0` in the loader. It stops at reboot and is started again by the loader.

## Step 4 — load at boot (ask the user first)

Without this, Wi‑Fi is gone after a reboot. Ask, then:

```sh
sh install.sh autoload enable
```

This adds a marked block (`# >>> qnap-rtl8852cu-wifi >>>`) to `autorun.sh` on the QTS config
partition. Anything else in that file is kept. The block starts the loader in the background
(it waits for the data volume and the adapter), so boot is not delayed.

- `AUTORUN_SETTING_OFF`: QTS only runs `autorun.sh` if "Run user defined startup processes
  (autorun.sh)" is on (Control Panel → Hardware; the place and wording vary by QTS version).
  Explain it and ask. The user can switch it on in the UI, or, if they agree, re-run with
  `--allow-autorun-setting`.
- "already starts load-8852cu.sh outside the managed block": someone already added a hook by hand
  (e.g. following the README's manual steps). Boot loading is already set up; leave it.

## Step 5 — confirm

```sh
sh install.sh status
```

Expect `MODULE_LOADED=yes`, `WLAN0=present`, `QTS_REGISTERED=yes`, `BAND_WATCH=running`, and
(after Step 4) `AUTORUN_HOOK=yes`. After the user connects in the UI, `WIFI_wpa_state=COMPLETED`,
an `ip_address` and `WIFI_BAND=` (band, channel, width). Don't reboot to test unless the user wants to. If they do: the loader runs a few
minutes after boot (it waits for QTS NetworkService), and `LAST_LOADER_RUN=` lines in `status`
show how it went.

## Before a QTS update (optional, ask first)

`check` lists the QTS builds compared offline as `CHECKED_OFFLINE=`. If the user wants to update to
one of them and keep Wi‑Fi without a manual step afterwards, tell them whether the module has run on
that build (`, tested: …` at the end of the line; QTS 5.2.11.3683 was tested on a TS-464C2) or was
only compared offline (then explain it as for `ABI_MATCH`). Only if they agree, re-install with `--accept-checked-builds`,
into the folder the boot hook starts (`--dir`, see `AUTORUN_HOOK_LOADER=` in `status`).
`status` then shows `ALSO_LOADS_ON=`. After the update the loader loads the module at boot. The
first load on that kernel is a single try: if Wi‑Fi does not then stay connected for 2 minutes
(crash, hang, no connection), it does not load there again (`UNTESTED_KERNEL_STATE=trying …`, and a
`NOT loading` line in the loader log). If the NAS is reachable only over this Wi‑Fi, ask the user
to plug in a network cable for the update.

## Normal things that look like errors

- `dmesg` shows a cfg80211 `WARNING … net/wireless/sme.c:757 __cfg80211_connect_result` once per
  Wi‑Fi connect. Harmless; the connection works. Cause: this vendor driver with QTS's
  `wpa_supplicant -D wext`.
- `iw dev wlan0 link` says "Not connected" and `wpa_cli signal_poll` shows nonsense even while
  connected. Use `wpa_cli -i wlan0 status` instead. Signal strength in the QTS UI may be wrong.
  The QTS UI shows the protocol as "802.11 b/g/n" even on Wi‑Fi 6; `WIFI_BAND=` in `status` is right.
- On a network whose 2.4 and 5 GHz halves share one name, Wi‑Fi drops for ~2 s shortly after it
  connects and comes back on 5 GHz. That is the 5 GHz watcher: the driver reports no usable signal
  strength, so wpa_supplicant picks a band blindly, and the watcher moves it to 5 GHz on each connect
  and once more 5 minutes later. It logs `5G: …` lines in `<install dir>/logs/boot-load.log`.
- No 6 GHz networks (kernel 5.10 has no 6 GHz support for this driver).
- While the driver loads, the adapter drops off USB and comes back a few seconds later (`USB disconnect`,
  then `new SuperSpeed … USB device`). That is the switch from USB 2 to USB 3 mode (`USB_MODE=auto` in
  the loader). Before the driver is loaded `ADAPTER_USB=480M` is normal: every adapter starts in USB 2
  after power-up. A plain reboot keeps USB powered, so the adapter usually stays at 5000M and the loader
  does not switch it again.
- `dmesg | grep -i oops` matches `ramoops` lines. Those are QTS's crash-log facility, not a crash.

## Troubleshooting

- `LOADER_LOG=… NetworkService not ready`: QTS was busy (e.g. right after boot). Wait a minute and
  run `sh install.sh install` again.
- `insmod 8852cu FAILED`: run `dmesg | tail -50` and report it to the user. Do not retry in a loop
  and do not try other module files.
- `wlan0 did not appear`: check `dmesg | tail -50` for USB or firmware errors; ask the user to
  replug the adapter.
- Wi‑Fi drops or the adapter disappears after the USB 3 switch (some adapters dislike 10 Gbps
  ports): with the user's OK set `USB_MODE=0` in `<install dir>/load-8852cu.sh` (re-installs keep
  it), then ask them to shut the NAS down and power it on again, or replug the adapter. A plain reboot
  keeps the adapter in USB 3. Trying another USB port is also worth suggesting.
- The user wants 2.4 GHz, or 5 GHz is slow or unstable here (the watcher cannot see signal strength):
  with the user's OK set `PREFER_5G=0` in `<install dir>/load-8852cu.sh` and run
  `sh install.sh install` again. That stops the watcher at once, and re-installs keep the setting.
- Adapter visible in QTS but cannot connect: that happens in the QTS UI and the Wi‑Fi router;
  check `wpa_cli -i wlan0 status` and the QTS system log.
- Wi‑Fi gone after a QTS update: expected. The loader refuses a kernel it was not installed for and
  writes `kernel changed … NOT loading` in `<install dir>/logs/boot-load.log`. Download the latest
  version of this repository and run `check` again; follow its verdict. Install into the folder the
  boot hook starts (`AUTORUN_HOOK_LOADER=` in `status`; pass it with `--dir` if it is not the default),
  or the hook keeps starting the old loader.

## Uninstall (ask first)

```sh
DRYRUN=1 sh install.sh uninstall     # shows what would change
sh install.sh uninstall              # removes the boot hook and the "USB Wi-Fi" entry in QTS
```

If you reach the NAS through its Wi‑Fi IP address, uninstalling cuts that connection; use the wired address. The module stays loaded until a reboot (recommended). `--unload` removes it right away (untested
with this driver), `--purge` also deletes the install dir.

## Rebuilding for another kernel (only if the user asks)

`KERNEL_MISMATCH` means the module must be built for the user's kernel. The README section
"给其他型号自己编译" and `build-scripts/` describe how the author did it: QNAP's GPL kernel
source from SourceForge, a Debian 11 container in Container Station, QNAP's extra compiler
defines, and, most importantly, **a verification step that rebuilds stock modules (`8021q`,
`cfg80211`) and compares them with the ones on the NAS before the new driver is loaded.** Never
skip that step. It needs several GB of disk, a few GB of downloads and some hours, and a kernel
other than `5.10.60-qnap` may need further changes. Agree on this with the user before starting.
After a successful, verified build, install the new module by hand (the README describes the
manual install) and set `EXPECT_REL` / `EXPECT_VER` in `load-8852cu.sh` to the new kernel.

## Report back to the user

Finish with a short summary in the user's language: the verdict and why, what was installed
where, whether boot loading is on, what they still need to do in the QTS UI, and how to undo it
(`sh install.sh uninstall`).
