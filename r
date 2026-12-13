#!/bin/bash
# Restore, IceAir office: the starter. One line on the paper sheet fetches this file, checks its fingerprint and runs it
# on an EMPTY Ubuntu 24.04 machine (a rented server or a PC). It is public on purpose and holds no secret.
#
# What it does, in order:
#   1. checks the machine (Ubuntu 24.04, x86-64, empty) and closes its doors: firewall on, security updates automatic
#   2. installs restic (the backup program) and asks for the three values of the paper sheet; tests them at once
#      (spaces and line ends a paste brings along are dropped; a wrong value is named and asked again; a wrong clock
#      on the machine is set right first)
#   3. takes the office's own restore program out of the encrypted backup (the code is in there, not on the internet)
#   4. hands over to it for a REHEARSAL: the office restored as a private copy. Nothing goes live. Going live is a
#      second, deliberate command that the rehearsal names at its end.
# The values are read from the keyboard without being shown, given to restic through its environment only, and kept in
# one root-only file in memory (/run) for the hand-over; that file is removed when this script ends, however it ends.
# An unattended rehearsal puts the same three lines in /root/restore-values (root's, mode 600) and is asked nothing.
set -euo pipefail
set -E
export LC_ALL=C

# --- settings (the tests run a copy with these lines swapped) ---
REPOSITORY=s3:https://7e57ca3859a9e57b9f15f2a445d1ec3b.eu.r2.cloudflarestorage.com/iceair-restic
BACKUP_HOST=iceair-server
RELEASES=/opt/iceair/releases
KIT=/root/iceair-restore-kit
GIVEN=/root/restore-values
VALUES=/run/iceair-restore-values
OSREL=/etc/os-release
SSHD_DROPIN=/etc/ssh/sshd_config.d/00-restore.conf
AUTO_UPGRADES=/etc/apt/apt.conf.d/20auto-upgrades
KEY_FILES="/root/.ssh/authorized_keys /home/*/.ssh/authorized_keys"
TTY=/dev/tty
NEED_ROOT=1
MIN_FREE_GB=10
# --- end of settings ---

say() { printf '%s\n' "$*"; }
SAID=0 DONE=0 LINE=""
stop() { SAID=1; say ""; say "STOPPED: $*"; exit 1; }

# 1. the machine -------------------------------------------------------------------------------------------------------
say "Restore: IceAir office. This starter holds no secret; it will ask for the three values of the paper sheet."
if [ "$(uname -s)" = Darwin ]; then
  stop "this is a Mac. This line restores the IceAir office onto an Ubuntu 24.04 server or PC. The rentals' restore onto a new Mac is a different path and is not built into this line yet: follow section 2 of the paper sheet. Nothing was changed."
fi
ID="" VERSION_ID="" PRETTY_NAME=""
if [ -r "${OSREL}" ]; then . "${OSREL}"; fi
if [ "$(uname -s)" != Linux ] || [ "${ID}" != ubuntu ] || [ "${VERSION_ID}" != 24.04 ] || [ "$(uname -m)" != x86_64 ]; then
  stop "this line needs Ubuntu 24.04 on an ordinary 64-bit Intel/AMD machine (a rented server or a PC). This machine is: ${PRETTY_NAME:-$(uname -s)}, $(uname -m). Nothing was changed."
fi
if [ "${NEED_ROOT}" = 1 ] && [ "$(id -u)" != 0 ]; then
  say "(this needs administrator rights: sudo may ask for your password)"
  exec sudo bash "$0" "$@"
fi
trap 'LINE=$LINENO' ERR
trap 'rm -f "${VALUES:?}"; rm -rf "${KIT:?}"; if [ "${DONE}" = 0 ] && [ "${SAID}" = 0 ]; then say ""; say "STOPPED unexpectedly${LINE:+ (line ${LINE})}. Nothing is live. It is safe to run the same line again."; fi' EXIT
if systemctl is-active --quiet iceair-office.service 2>/dev/null || systemctl is-enabled --quiet iceair-office.service 2>/dev/null; then
  stop "an IceAir office is running on this machine. This line is for an EMPTY machine. Nothing was changed."
fi
FREE=$(df -BG --output=avail / 2>/dev/null | tail -n 1 | tr -cd '0-9' || true)
if [ "${FREE:-0}" -lt "${MIN_FREE_GB}" ]; then stop "this machine has only ${FREE:-0} GB of free disk; the office needs at least ${MIN_FREE_GB} GB. Nothing was changed."; fi
say "This is ${PRETTY_NAME} on x86-64, ${FREE} GB free: ok."

# the doors, and restic ------------------------------------------------------------------------------------------------
say ""
say "[1/4] Closing the doors (firewall on: nothing comes in except SSH; automatic security updates) and installing restic."
export DEBIAN_FRONTEND=noninteractive
n=0
until apt-get -o DPkg::Lock::Timeout=600 -q update >/dev/null 2>&1 \
   && apt-get -o DPkg::Lock::Timeout=600 -q -y install ufw unattended-upgrades restic ca-certificates >/dev/null 2>&1; do
  n=$((n + 1))
  if [ "${n}" -ge 4 ]; then stop "Ubuntu's programs could not be installed (apt-get: ufw, restic). No internet from this machine? Nothing else was changed."; fi
  say "      (the machine is still busy with its own setup; trying again in 20 seconds)"
  sleep 20
done
for p in 22 $(sshd -T 2>/dev/null | sed -n 's/^port //p'); do ufw allow "${p}/tcp" >/dev/null; done
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw --force enable >/dev/null
if [ ! -e "${AUTO_UPGRADES}" ]; then
  printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' >"${AUTO_UPGRADES}"
fi
# password login off, but only when a key is installed: never lock out the person who is running this
KEYS=0
for f in ${KEY_FILES}; do if [ -s "${f}" ]; then KEYS=1; fi; done
if [ "${KEYS}" = 1 ] && [ -d "${SSHD_DROPIN%/*}" ]; then
  printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' >"${SSHD_DROPIN}"
  if sshd -t 2>/dev/null; then systemctl reload ssh 2>/dev/null || true; else rm -f "${SSHD_DROPIN:?}"; fi
  say "      Firewall on. SSH: password login off (the installed key keeps working)."
else
  say "      Firewall on. SSH: no key is installed on this machine, so password login stays as it is (keep that password long)."
fi

# 2. the three values --------------------------------------------------------------------------------------------------
K="" S="" P="" WHY=""
clean() { # <variable>: the value without spaces, tabs and line ends (a paste often brings one along; no value holds any)
  local v=${!1}
  v=${v//[[:space:]]/}
  printf -v "$1" '%s' "${v}"
}
tidy() { # all three cleaned; the first two the right way round (a key id has 32 characters, its secret 64)
  local t
  clean K; clean S; clean P
  if [ "${#K}" = 64 ] && [ "${#S}" = 32 ]; then t=${K}; K=${S}; S=${t}; say "      (the first two values were the other way round: taken as key id and secret)"; fi
}
# The backup store refuses every request from a machine whose clock is more than 15 minutes off, and restic then says
# things that sound like a wrong key. So the clock is compared with the store's own (its HTTP Date line) and set when it
# is off. No answer from the store at all (NOSTORE), and restic failing too, is the one real "no internet".
NOSTORE=0
clock() {
  local d net now off
  d=$(curl -sI -m 15 "${REPOSITORY#s3:}" 2>/dev/null | tr -d '\r' | sed -n 's/^[Dd]ate: //p' | head -n 1 || true)
  if [ -z "${d}" ]; then NOSTORE=1; return 0; fi
  net=$(date -d "${d}" +%s 2>/dev/null || true)
  now=$(date +%s)
  if [ -z "${net}" ]; then return 0; fi
  off=$((now - net))
  if [ "${off}" -lt 0 ]; then off=$((0 - off)); fi
  if [ "${off}" -gt 120 ]; then
    if date -s "${d}" >/dev/null 2>&1; then say "      (this machine's clock was off by $((off / 60)) minutes: set from the internet)"
    else stop "this machine's clock is off by $((off / 60)) minutes, and the backup store refuses that. Set the clock (sudo timedatectl set-ntp true), then run the same line again."; fi
  fi
}
opens() { # do the values open the backup? 0 yes; 1 the password is wrong; 2 the key pair is refused; 3 other (WHY)
  local out rc=0
  out=$(AWS_ACCESS_KEY_ID=${K} AWS_SECRET_ACCESS_KEY=${S} RESTIC_PASSWORD=${P} restic -r "${REPOSITORY}" --no-lock cat config 2>&1 >/dev/null) || rc=$?
  if [ "${rc}" = 0 ]; then return 0; fi
  case "${out}" in
    *"wrong password"*) return 1 ;;
    *"Access Key Id"*|*InvalidAccessKeyId*|*SignatureDoesNotMatch*|*"signature we calculated"*|*"Credential access key"*|*AccessDenied*|*"Access Denied"*|*Unauthorized*|*"invalid header field"*) return 2 ;;
  esac
  out=$(printf '%s\n' "${out}" | tail -n 1 | tr -cd '[:print:]' | cut -c1-160 || true)
  out=${out//"${K}"/<key id>}; out=${out//"${S}"/<secret>}; out=${out//"${P}"/<password>}
  WHY=${out:-restic said nothing}
  return 3
}
ask() { # <variable> <question>: pasted or typed, not shown
  local v=""
  printf '      %s: ' "$2"
  IFS= read -r -s v <&3 || true
  printf '\n'
  printf -v "$1" '%s' "${v}"
}
say ""
if [ -f "${GIVEN}" ]; then
  say "[2/4] The backup's three values: from ${GIVEN} (an unattended rehearsal)."
  if [ "${NEED_ROOT}" = 1 ] && [ "$(stat -c '%u %a' "${GIVEN}")" != "0 600" ]; then stop "${GIVEN} must belong to root with mode 600."; fi
  while IFS= read -r line || [ -n "${line}" ]; do # split at the FIRST "=" only: a value may hold or end with one
    line=${line%$'\r'}; name=${line%%=*}; v=${line#*=}
    case "${v}" in \"*\") v=${v#\"}; v=${v%\"} ;; esac
    case "${name}" in AWS_ACCESS_KEY_ID) K=${v} ;; AWS_SECRET_ACCESS_KEY) S=${v} ;; RESTIC_PASSWORD) P=${v} ;; esac
  done <"${GIVEN}"
  tidy
  if [ -z "${K}" ] || [ -z "${S}" ] || [ -z "${P}" ]; then stop "${GIVEN} does not hold the three values (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, RESTIC_PASSWORD)."; fi
  clock
  rc=0; opens || rc=$?
  case "${rc}" in 0) ;; 1) stop "the backup's password in ${GIVEN} is not the right one." ;; 2) stop "the key pair in ${GIVEN} is refused by the backup store." ;; *) stop "the backup could not be opened (${WHY})." ;; esac
else
  say "[2/4] The backup's three values, from the paper sheet (or your password manager)."
  say "      Paste each one, then press Enter. Nothing is shown while you paste; that is intended."
  if ! ( : <"${TTY}" ) 2>/dev/null; then stop "there is no keyboard to ask on (and no ${GIVEN}). Nothing is live."; fi
  exec 3<"${TTY}"
  clock
  ask K "Sheet section 1, AWS_ACCESS_KEY_ID"
  ask S "Sheet section 1, AWS_SECRET_ACCESS_KEY"
  ask P "Sheet section 3, RESTIC_PASSWORD (IceAir, R2 repository)"
  tries=0
  while :; do
    tidy
    rc=0
    if [ -z "${K}" ] || [ -z "${S}" ]; then rc=2; elif [ -z "${P}" ]; then rc=1; else opens || rc=$?; fi
    tries=$((tries + 1))
    if [ "${rc}" != 0 ] && [ "${tries}" -ge 6 ]; then stop "the values were not right six times. Nothing is live; check the sheet and run the same line again."; fi
    case "${rc}" in
      0) break ;;
      1) say "      NOT RIGHT: the password (third value) does not open the backup. You gave ${#P} characters; the sheet says how many it has. Once more (Ctrl-C stops):"
         ask P "Sheet section 3, RESTIC_PASSWORD (IceAir, R2 repository)" ;;
      2) say "      NOT RIGHT: the key pair (first two values) is refused. You gave ${#K} and ${#S} characters; a key id has 32, its secret 64. Once more (Ctrl-C stops):"
         ask K "Sheet section 1, AWS_ACCESS_KEY_ID"; ask S "Sheet section 1, AWS_SECRET_ACCESS_KEY" ;;
      *) if [ "${NOSTORE}" = 1 ]; then stop "the backup store does not answer from this machine (${WHY}): no internet here, or Cloudflare is down. Nothing is live; run the same line again later."; fi
         say "      NOT RIGHT: the backup did not open (${WHY}). All three once more (Ctrl-C stops):"
         ask K "Sheet section 1, AWS_ACCESS_KEY_ID"; ask S "Sheet section 1, AWS_SECRET_ACCESS_KEY"
         ask P "Sheet section 3, RESTIC_PASSWORD (IceAir, R2 repository)" ;;
    esac
  done
fi
say "      The three values are right: the backup opens."
( umask 077; printf 'AWS_ACCESS_KEY_ID=%s\nAWS_SECRET_ACCESS_KEY=%s\nRESTIC_PASSWORD=%s\n' "${K}" "${S}" "${P}" >"${VALUES}" )

# 3. the office's own restore program, out of the backup ---------------------------------------------------------------
say ""
say "[3/4] Taking the office's restore program out of the encrypted backup."
rm -rf "${KIT:?}"
mkdir -m 700 "${KIT}"
if ! AWS_ACCESS_KEY_ID=${K} AWS_SECRET_ACCESS_KEY=${S} RESTIC_PASSWORD=${P} restic -r "${REPOSITORY}" --no-lock restore latest \
       --host "${BACKUP_HOST}" --include "${RELEASES}" --target "${KIT}" >/dev/null 2>&1; then
  stop "the newest backup could not be read (restic restore). Nothing is live; run the same line again."
fi
REL=""
for d in "${KIT}${RELEASES}"/*; do if [ -f "${d}/deploy/linux/restore-server.sh" ]; then REL=${d}; fi; done
if [ -z "${REL}" ]; then stop "the newest backup holds no office program (it is from before the office's code was added to the backup). Nothing is live."; fi
K="" S="" P=""
C=${REL##*/}
say "      Office version ${C:0:8}."

# 4. hand over: the rehearsal ------------------------------------------------------------------------------------------
say ""
say "[4/4] Restoring the office as a REHEARSAL (a few minutes). Nothing goes live; the real office is not touched."
SAID=1 # from here on the restore program says itself where and why it stopped
rc=0
bash "${REL}/deploy/linux/restore-server.sh" --drill --values "${VALUES}" "$@" || rc=$?
DONE=1 # the values file and the kit are removed on the way out (the trap above), whatever happened
exit "${rc}"
