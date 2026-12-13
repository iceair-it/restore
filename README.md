# restore

One file, `r`: the starter for bringing the IceAir office (iceair.it) back on an empty machine.

It is public on purpose. It holds **no secret, no customer data and none of the office's code**. Everything else comes
out of an encrypted backup, and only the three values printed on a paper sheet open that backup.

## The line

The paper sheet prints one line. On an empty Ubuntu 24.04 machine (a rented server or a PC, 64-bit Intel/AMD):

```
curl -fsSLo r https://<where this file is published>/r && openssl sha256 r | grep -q '= <first 20 characters of its fingerprint>' && bash r
```

The fingerprint is on the paper, not here. If this file is ever changed, its fingerprint no longer matches the paper
and the line stops before anything runs (it prints nothing).

## What `r` does

1. Checks the machine (Ubuntu 24.04, x86-64, no office on it yet) and closes its doors: firewall on, nothing comes in
   except SSH, security updates automatic; password login for SSH off when a key is installed.
2. Installs `restic` and asks for the three values of the paper sheet. They are not shown while pasted and are tested
   at once. Spaces and line ends that a paste brings along are dropped, the first two values the wrong way round are
   put right, a wrong value is named (the key pair, or the password) and asked again, and a wrong clock on the machine
   is set right first, because the backup store refuses requests from a machine whose clock is off.
3. Takes the office's own restore program out of the encrypted backup.
4. Hands over to it for a **rehearsal**: the office restored as a private copy on that machine. Nothing goes live.
   Going live is a second, deliberate command (`sudo iceair-go-live`) that the rehearsal names at its end.

On anything but Ubuntu 24.04 x86-64 it stops with one sentence and changes nothing.

## For whoever maintains it

The source of this file is the office's private repository (`deploy/restore/r`, tested by
`test/linux-restore-starter.test.js`). Never edit it here. A changed `r` means a new fingerprint: publish it, run
`make-restore-line.sh`, and print the paper sheet again. A monthly rehearsal runs the published line exactly as printed
on an empty rented server and raises an alarm when it no longer ends with `REHEARSAL OK`, or when the values on the
paper are no longer the ones that open the backup.
