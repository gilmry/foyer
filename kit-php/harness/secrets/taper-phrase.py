#!/usr/bin/env python3
"""Gates seulement : lance une commande dans un pseudo-terminal et tape une phrase de passe à
chaque invite « passphrase ». Usage : PHRASE=… taper-phrase.py <commande> [args…].
Code de sortie : celui de la commande. Jamais pour un vrai secret (la phrase est en variable)."""
import os
import pty
import select
import sys
import time

phrase = os.environ["PHRASE"].encode()
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
tampon, limite = b"", time.time() + 180
while time.time() < limite:
    prets, _, _ = select.select([fd], [], [], 1)
    if not prets:
        continue
    try:
        morceau = os.read(fd, 4096)
    except OSError:
        break
    if not morceau:
        break
    sys.stdout.buffer.write(morceau)
    sys.stdout.flush()
    tampon = (tampon + morceau)[-256:]
    if b"passphrase" in tampon.lower() and tampon.rstrip().endswith(b":"):
        time.sleep(0.2)
        os.write(fd, phrase + b"\r")
        tampon = b""
else:
    os.kill(pid, 9)
_, statut = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(statut))
